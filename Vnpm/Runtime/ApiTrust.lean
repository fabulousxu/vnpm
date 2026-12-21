import Vnpm.Api.PackAttest
import Vnpm.Runtime.Sigstore
import Vnpm.Runtime.Config
import Vnpm.Api.Pack
import Vnpm.Runtime.RegistrySignature

namespace Vnpm.Runtime.ApiTrust

open Vnpm.Api

/-- Supplied by the installed JS bridge from its own process.execPath.
    Neither registry metadata nor the caller's request selects a command. -/
def node : IO (Option String) := do
  let some path ← IO.getEnv "VNPM_API_NODE" | return none
  if Pack.absolute path && path != (← IO.appPath).toString then return some path
  return none

def signatures (data : Json) : IO Result := do
  let input ← match PackTrust.read data with
    | .ok value => pure value
    | .error e => return .error e
  let some exe ← node | return .error (PackTrust.failure Audit.Signatures.badReply)
  let results ← RegistrySignature.check exe input.metadata input.ring
  return PackTrust.reply input.metadata results

private def bundle (ctx : Config.Context) (input : PackAttest.Input)
    (raw : Json) (key : Option String) : ExceptT Api.Error IO (Except String Unit) := do
  let reply ← match ← Sigstore.verifyAudit ctx input.cache raw key input.offline with
    | .ok value => pure value
    | .error message => throw {code := "ESIGSTORE",message}
  if let some e := reply.get? "failure" then
    if e.text "code" == "ETUFCACHE" then throw PackAttest.unsafeCache
    if e.text "code" == "ENOTCACHED" then
      throw {code := "ENOTCACHED",message := "Offline TUF cache miss"}
    return .error (Config.redact (e.text "message" "Attestation verification failed"))
  if reply.get "verified" != .bool true then throw (PackTrust.failure Audit.Signatures.badReply)
  return .ok ()

def attestations (data : Json) : IO Result := do
  let input ← match PackAttest.prepare data with
    | .ok value => pure value
    | .error e => return .error e
  let some exe ← node | return .error (PackTrust.failure Audit.Signatures.badReply)
  let ctx := { (← Runtime.context) with nodeExe := exe }
  if !PackAttest.permitted ctx.home ctx.cwd input.cache then return .error PackAttest.unsafeCache
  let m := input.subject.metadata
  let checked ← (Audit.Attestation.validate m input.ring (bundle ctx input) input.entries).run.run
  return checked.bind (PackAttest.reply m)

end Vnpm.Runtime.ApiTrust
