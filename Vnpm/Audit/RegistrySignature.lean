import Vnpm.Audit.Signatures
import Vnpm.Registry.Manifest

namespace Vnpm.Audit.Signatures

open Registry

abbrev Error := Pick.Error

structure Key where
  id : String
  bytes : String
  expires : Option String := none
  deriving Repr, BEq

def malformedKey : Error := {code := "EINVALIDSIGNATUREKEY",message := "Invalid registry public key"}

def key (tuf : Bool) (data : Json) : Except Error Key := do
  let raw := data.get "publicKey"
  let bytes := if tuf then raw.text "rawBytes" else data.text "key"
  let id := data.text (if tuf then "keyId" else "keyid")
  let expires := if tuf then (raw.get "validFor").get "end" else data.get "expires"
  if id.isEmpty || bytes.isEmpty || (Binary.decode64 bytes).isNone then throw malformedKey
  if expires != .null && expires.string?.isNone then throw malformedKey
  return ⟨id,bytes,expires.string?.filter (!·.isEmpty)⟩

def keys (tuf : Bool) (data : Json) : Except Error (List Key) := do
  let .arr records := data.get "keys" | throw malformedKey
  records.mapM (key tuf)

def Key.valid (k : Key) (time : Option Int) :=
  k.expires.all fun date =>
    time.any fun atTime => (ReleaseTime.millis date).any (atTime < ·)

structure Signature where
  keyId : String
  value : String
  deriving Repr, BEq

def signature (raw : Json) : Except Error Signature := do
  let some k := (raw.get "keyid").string? |
    throw {code := "EMISSINGSIGNATUREKEY",message := "Missing registry signature key identifier"}
  let some v := (raw.get "sig").string? |
    throw {code := "EINVALIDSIGNATURE",message := "Missing registry signature data"}
  return ⟨k,v⟩

structure Metadata where
  info : Info
  resolved : Option String
  integrity : Option String
  published : String
  signatures : List Signature
  attestations : Option Json
  deriving Repr

def missingTime := "2015-01-01T00:00:00.000Z"

def canonical (info : Info) :=
  Package.Name.validOld info.name && SemVer.clean info.version true == some info.version

def mismatch (message : String) : Error := {code := "EMANIFESTMISMATCH",message}

/-- The selected object came from the exact version key. Check its identity
    before adding normalized fields such as _id, _signatures or _time. -/
def identity (info : Info) (raw : Json) : Except Error Unit := do
  let actual := raw.text "name" "undefined" ++ "@" ++ raw.text "version" "undefined"
  if raw.text "name" != info.name then
    throw (mismatch (s!"{info.name} registry manifest has mismatched package name: " ++
      s!"expected {info.name} but got {actual}"))
  if Package.Update.truthy (raw.get "_id") && raw.text "_id" != actual then
    throw (mismatch (s!"{actual} registry manifest has mismatched id: " ++
      s!"expected {actual} but got {raw.text "_id"}"))
  if raw.text "version" != info.version then
    throw (mismatch (s!"{actual} registry manifest has mismatched version: " ++
      s!"listed in the packument as {info.version}"))

def usable (value : String) :=
  let hashes := Integrity.parse value
  !hashes.isEmpty && hashes.all fun h =>
    (Binary.decode64 h.digest).any fun bytes => bytes.size == h.alg.bytes

def signatures (dist : Json) : Except Error (List Signature) :=
  match dist.get "signatures" with
  | .null => pure []
  | .arr xs => xs.mapM signature
  | _ => throw {code := "EINVALIDSIGNATURE",message := "Invalid registry signature list"}

def guardIntegrity (m : Metadata) : Except Error Metadata :=
  if (!m.signatures.isEmpty || m.attestations.isSome) && !m.integrity.any usable then
    .error {code := "EINTEGRITY",message := "Missing or malformed signed integrity for " ++ m.info.id}
  else .ok m

def inspect (info : Info) (doc : Json) (includeStaged := false) : Except Error Metadata := do
  unless canonical info do throw (mismatch ("Invalid installed package identity: " ++ info.id))
  let raw ← Pick.pick doc info.version {includeStaged}
  identity info raw
  let dist := raw.get "dist"
  let resolved := (dist.get "tarball").string?
  let integrity := Manifest.integrity dist
  let time := (doc.get "time").get info.version
  let published := if Package.Update.truthy time then time.string?.getD "" else missingTime
  let signatures ← signatures dist
  let attestations := (dist.get? "attestations").filter Package.Update.truthy
  guardIntegrity { info,resolved,integrity,published,signatures,attestations }

def current (id description keyId : String) (ring : List Key) (time : Option Int) : Except Error Key := do
  let title := s!"{id} has {description} with keyid: {keyId} but "
  let some k := ring.find? (·.id == keyId) |
    throw {code := "EMISSINGSIGNATUREKEY",message := title ++ "no corresponding public key can be found"}
  if !k.valid time then
    throw {code := "EEXPIREDSIGNATUREKEY",message := title ++
      "the corresponding public key has expired " ++ k.expires.getD ""}
  return k

structure Job where
  key : Key
  message : String
  signature : Signature
  deriving Repr, BEq

def authorize (m : Metadata) (ring : List Key) (sig : Signature) : Except Error Job := do
  let k ← current m.info.id "a registry signature" sig.keyId ring (ReleaseTime.millis m.published)
  let some integrity := m.integrity |
    throw {code := "EINTEGRITY",message := "Missing signed integrity for " ++ m.info.id}
  return ⟨k,m.info.id ++ ":" ++ integrity,sig⟩

def plan (m : Metadata) (ring : List Key) := m.signatures.map (authorize m ring)

def rejected (id : String) (j : Job) : Failure :=
  {problem := .signature,keyId := some j.key.id,signature := some j.signature.value
   message := s!"{id} has an invalid registry signature with keyid: {j.key.id} and signature: {j.signature.value}"}

def badReply : Error := {code := "EVERIFIER",message := "Invalid registry signature verifier response"}

/-- Keep errors in signature order, including a key failure after a
    rejected signature. A missing result is never an affirmative result. -/
def review (id : String) : List (Except Error Job) → List (Except Error Bool) →
    Except Error (Option Failure)
  | [], [] => .ok none
  | .error e :: _, _ => .error e
  | .ok _ :: _, .error e :: _ => .error e
  | .ok j :: _, .ok false :: _ => .ok (some (rejected id j))
  | .ok _ :: xs, .ok true :: ys => review id xs ys
  | _, _ => .error badReply

def assess (m : Metadata) (ring : List Key) (answers : List (Except Error Bool)) :
    Except Error (Except Failure Bool) := do
  match ← review m.info.id (plan m ring) answers with
  | some f => return .error f
  | none => return .ok (!m.signatures.isEmpty)

end Vnpm.Audit.Signatures
