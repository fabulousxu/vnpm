import Vnpm.CLI.SignatureReport
import Vnpm.Audit.Attestation
import Vnpm.Runtime.SignatureTrust
import Vnpm.Runtime.RegistrySignature
import Vnpm.Runtime.Trees

namespace Vnpm.Runtime.AuditSignatures

open Vnpm.Audit Signatures RegistryAPI CLI Registry

def checkBundle (loaded : Loaded) (store : SignatureTrust.Store) (bundle : Json)
    (key : Option String) : Run (Except String Unit) := do
  let cfg := loaded.config
  let reply ← take ((← Sigstore.verifyAudit loaded.ctx store.cache bundle key).mapError
    (commandError cfg "ESIGSTORE"))
  if let some e := reply.get? "failure" then
    if e.text "code" == "ETUFCACHE" then throw (SignatureTrust.providerFailure cfg e)
    return .error (Config.redact (e.text "message" "Attestation verification failed"))
  unless reply.get "verified" == .bool true do
    throw (commandError cfg "ESIGSTORE" "Unexpected Sigstore verification response")
  return .ok ()

def attestations (loaded : Loaded) (cl : HttpClient.Client) (store : SignatureTrust.Store)
    (m : Metadata) (ring : List Key) (signed : Bool) : Run (Except Failure Verified) := do
  let some descriptor := m.attestations | return .ok {signed}
  let source ← SignatureTrust.checked cl.cfg (Trust.source cl.cfg m.info.registry)
  let some url := Audit.Attestation.endpoint source.url descriptor |
    throw (commandError cl.cfg "EUNSAFEURL" "Invalid registry attestation endpoint")
  let body ← direct cl {url := url.format,cache := false}
  let items ← SignatureTrust.checked cl.cfg (Audit.Attestation.records m.info.id ring body)
  let decision ← (Audit.Attestation.validate m ring (checkBundle loaded store) items).run
  match ← SignatureTrust.checked cl.cfg decision with
  | .error bad => return .error bad
  | .ok () => return .ok {signed,attestations := some ⟨descriptor,items.map Audit.Attestation.Entry.raw⟩}

def inspectOne (loaded : Loaded) (cl : HttpClient.Client) (store : SignatureTrust.Store)
    (info : Info) : Run Checked := do
  let cfg := cl.cfg
  let some ring := store.rings[info.registry]? |
    throw (commandError cfg "ETUFTARGET" "Missing registry verification key response")
  let req ← take ((Package.Spec.request (some info.name) info.version).mapError fun e =>
    commandError cfg e.code e.message)
  if HttpClient.registry cfg req.scope? != info.registry then
    throw (commandError cfg "EUNSAFEREGISTRY" "Unexpected manifest registry")
  let packet ← take ((← cl.packument req true false).mapError (·.result))
  log packet.notice
  let m ← SignatureTrust.checked cfg (Signatures.inspect info packet.data (cfg.flag "include-staged"))
  let signed ← SignatureTrust.checked cfg (← RegistrySignature.check loaded.ctx.nodeExe m ring)
  let verdict ← match signed with
    | .error bad => pure (.error bad)
    | .ok valid => attestations loaded cl store m ring valid
  return {info,supported := !ring.isEmpty,integrity := m.integrity,resolved := m.resolved,verdict}

def run (loaded : Loaded) : Run Result := do
  let cfg := loaded.config
  let project ← take (← projectTree loaded "audit" (allowVirtual := false))
  let startTime ← IO.monoMsNow
  let scope ← take ((Bulk.scope project.tree project.selected cfg).mapError
    (graphError cfg "audit" project.tree.opts.root))
  let inventory ← value cfg (Signatures.inventory scope (fun s => HttpClient.registry cfg s))
  let cl ← start loaded "audit"
  let store ← SignatureTrust.load loaded cl inventory.registries
  let checks ← inventory.items.mapM (inspectOne loaded cl store)
  let report : Signatures.Report := ⟨checks⟩
  let elapsed := ((← IO.monoMsNow) - startTime) / 1000
  let text ← value cfg (SignatureReport.render report elapsed (cfg.flag "json")
    (cfg.string "color" == "always") (cfg.flag "include-attestations"))
  return {Result.output text with exitCode := report.exitCode}

end Vnpm.Runtime.AuditSignatures
