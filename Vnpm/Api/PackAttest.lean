import Vnpm.Api.PackTrust
import Vnpm.Api.PackRemote
import Vnpm.Audit.Attestation

namespace Vnpm.Api.PackAttest

open Audit.Signatures Audit.Attestation Registry Package

structure Subject where
  metadata : Metadata
  wanted : Spec.Request
  descriptor : Json

def manifest (m : Metadata) (description : Json) : Except Api.Error Metadata :=
  (guardIntegrity {m with attestations := some description}).mapError PackTrust.failure

def read : Json → Except Api.Error Subject
  | .arr [.str name,.str version,.str url,.str raw,input,descriptor] => do
    let .arr [_,_,.bool true] := input | throw Api.invalid
    let claims ← PackClaims.plan input
    let base ← PackTrust.manifest name version url .null claims []
    let m ← manifest base descriptor
    let .ok wanted := Spec.request (some name) raw | throw Api.invalid
    return ⟨m,wanted,descriptor⟩
  | _ => .error Api.invalid

def badTarget : Api.Error := {code := "EUNSAFEURL",message := "Invalid registry attestation endpoint"}

/-- A metadata URL contributes only its path. The registry and its
    credential scope were chosen by the caller before reading metadata. -/
def target (base : Address.URL) (strict : Bool) (descriptor : Json) : Except Api.Error Address.URL := do
  if !Oidc.secure base || !base.query.isEmpty || !strict then throw badTarget
  let some dest := endpoint base descriptor | throw badTarget
  return dest

def route : Json → Result
  | .arr [data,.str registry,.bool strict,.obj fields] => do
    let subject ← read data
    let some base := Address.parse registry | throw badTarget
    let dest ← target base strict subject.descriptor
    PackRemote.transport ⟨base,true⟩ dest (.obj fields)
  | _ => .error Api.invalid

def exact (s : Subject) : Bool :=
  s.wanted.name == some s.metadata.info.name && s.wanted.rawSpec == s.metadata.info.version

/-- Pacote will not authenticate a range or tag as a PURL, even when
    it currently selects the exact version named by the statement. -/
def checkSpec (s : Subject) (ring : List Key) (first : Entry) : Except Api.Error Unit := do
  if exact s then return ()
  let id := s.metadata.info.id
  let _ ← (selectKey id ring first).mapError PackTrust.failure
  let label := match Spec.registry s.wanted with
    | .ok (.version _) => (Spec.purl s.wanted "version" Spec.defaultRegistry).toOption.getD ""
    | _ => s.wanted.asString none none
  let signed := first.statement.get "subject" |>.items.head?.getD .null
  throw (PackTrust.failure (Audit.Attestation.invalid
    (s!"{id} package name and version (PURL): {label} doesn't match what was signed: " ++
      signed.text "name" "undefined")))

structure Input where
  subject : Subject
  ring : List Key
  entries : List Entry
  cache : String
  offline : Bool

def prepare : Json → Except Api.Error Input
  | .arr [data,body,.arr keys,.str cache,.bool offline] => do
    let s ← read data
    let ring ← (keys.mapM (key false)).mapError PackTrust.failure
    let entries ← (records s.metadata.info.id ring body).mapError PackTrust.failure
    let some first := entries.head? | throw Api.invalid
    checkSpec s ring first
    return ⟨s,ring,entries,cache,offline⟩
  | _ => .error Api.invalid

def unsafeCache : Api.Error := {code := "ETUFCACHE",message := "Unsafe TUF cache"}

/-- Trust roots may live in the user's cache. Never import an in-project
    trust root, even if a project is nested under HOME. -/
def permitted (home cwd path : String) :=
  Pack.absolute home && home != "/" && Pack.absolute path && path != home &&
    (Config.Path.ancestors path).contains home &&
    (!(Config.Path.ancestors cwd).contains home || cwd == home ||
      !(Config.Path.ancestors path).contains cwd)

def rejection (m : Metadata) (bad : Failure) : Api.Error :=
  {code := bad.problem.code,message := bad.message,details := [
    ("predicateType",.str (bad.predicateType.getD "")),
    ("keyid",(bad.keyId.map Json.str).getD .null),("signature",.str (bad.signature.getD "")),
    ("resolved",.str (m.resolved.getD "")),("integrity",.str (m.integrity.getD ""))]}

def reply (m : Metadata) : Except Audit.Signatures.Error (Except Failure Unit) → Result
  | .error e => .error (PackTrust.failure e)
  | .ok (.error bad) => .error (rejection m bad)
  | .ok (.ok ()) => .ok (.bool true)

end Vnpm.Api.PackAttest
