import Vnpm.Api.PackTrust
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

end Vnpm.Runtime.ApiTrust
