import Vnpm.Audit.Trust
import Vnpm.Registry.Provenance

namespace Vnpm.Audit.Attestation

open Signatures Registry

def invalid (message : String) : Error := {code := "EATTESTATIONSUBJECT",message}

def endpoint (base : Address.URL) (metadata : Json) : Option Address.URL := do
  let declared ← Address.parse (metadata.text "url")
  let path := declared.path
  let start := (base.path.dropSuffix "/").toString ++ "/-/npm/v1/attestations/"
  guard (path.startsWith start && path.length > start.length)
  let target ← Address.parse (base.origin ++ path)
  guard (Submit.under base target && target.path == path && target.query.isEmpty)
  return target

structure Entry where
  raw : Json
  bundle : Json
  keyId : Option String
  signature : String
  predicate : String
  statement : Json
  deriving Repr

def entry (raw : Json) : Except Error Entry := do
  let bundle := raw.get "bundle"
  let dsse := bundle.get "dsseEnvelope"
  let [signature] := (dsse.get "signatures").items | throw (invalid "Expected one attestation signature")
  let some sig := (signature.get "sig").string? | throw (invalid "Missing attestation signature")
  let statement ← (Provenance.extract bundle).mapError invalid
  return {raw,bundle,statement,keyId := (signature.get "keyid").string?,signature := sig
          predicate := raw.text "predicateType"}

def records (id : String) (ring : List Key) (body : Json) : Except Error (List Entry) := do
  let .arr raw := body.get "attestations" | throw (invalid "Missing attestations")
  if raw.isEmpty then throw (invalid "Expected at least one attestation")
  let xs ← raw.mapM entry
  let ids := (xs.filterMap Entry.keyId).filter (!·.isEmpty)
  if !ids.isEmpty && !ring.any (ids.contains ·.id) then
    throw {code := "EMISSINGSIGNATUREKEY"
           message := id ++ " has attestations but no corresponding public key(s) can be found"}
  return xs

def integrated (e : Entry) : Option Int := do
  let log ← ((e.bundle.get "verificationMaterial").get "tlogEntries").items.head?
  let raw ← log.get? "integratedTime"
  let seconds ← (raw.string?.getD raw.render).toInt?
  return seconds * 1000

def selectKey (id : String) (ring : List Key) (e : Entry) : Except Error (Option Key) := do
  let keyId := e.keyId.getD ""
  if keyId.isEmpty then return none
  return some (← current id "attestations" keyId ring (integrated e))

def expected (m : Metadata) : Except Error Provenance.Subject := do
  let r ← (Package.Spec.request (some m.info.name) m.info.version).mapError (fun e => invalid e.message)
  let purl ← (Package.Spec.purl r "version" Package.Spec.defaultRegistry).mapError (fun e => invalid e.message)
  let some value := m.integrity | throw (invalid "Missing attestation integrity")
  let [h] := Integrity.parse value | throw (invalid "Expected a single attestation digest")
  let some digest := Binary.decode64 h.digest | throw (invalid "Invalid attestation digest")
  if h.alg != .sha512 || digest.size != 64 then throw (invalid "Expected a SHA-512 attestation digest")
  return ⟨purl,Binary.hex digest⟩

def subject (id : String) (want : Provenance.Subject) (e : Entry) : Except Error Unit := do
  let [s] := (e.statement.get "subject").items | throw (invalid "Expected one attestation subject")
  let name := s.text "name" "undefined"
  let digest := (s.get "digest").text "sha512" "undefined"
  if (s.get "name").string? != some want.name then throw (invalid (s!"{id} package name and version (PURL): {want.name} " ++
    s!"doesn't match what was signed: {name}"))
  if ((s.get "digest").get "sha512").string? != some want.sha512 then throw (invalid (s!"{id} package integrity (hex digest): {want.sha512} " ++
    s!"doesn't match what was signed: {digest}"))
  if e.predicate.isEmpty || e.statement.text "predicateType" != e.predicate then
    throw (invalid "Unexpected attestation predicate type")

def authorize (m : Metadata) (ring : List Key) (e : Entry) : Except Error (Option Key) := do
  let selected ← selectKey m.info.id ring e
  subject m.info.id (← expected m) e
  return selected

def rejection (id : String) (e : Entry) (message : String) : Failure :=
  {problem := .attestation,message := id ++ " failed to verify attestation: " ++ message
   keyId := e.keyId,signature := some e.signature,predicateType := some e.predicate}

/-- Verification and authorization are required on the same bundle.
    Once one fails, later attestations cannot turn it into a success. -/
def validate {m : Type → Type} [Monad m] (manifest : Metadata) (ring : List Key)
    (check : Json → Option String → m (Except String Unit)) :
    List Entry → ExceptT Error m (Except Failure Unit)
  | [] => pure (.ok ())
  | e :: es => do
    let k ← ExceptT.mk (pure (authorize manifest ring e))
    match ← liftM (check e.bundle (k.map Key.bytes)) with
    | .error msg => return .error (rejection manifest.info.id e msg)
    | .ok () => validate manifest ring check es

end Vnpm.Audit.Attestation
