import Lean.Data.Json
import Vnpm.Runtime.RegistrySignature

namespace Tests.RegistrySignature

open Vnpm Audit.Signatures

def error (e : Error) := Lean.toJson [e.code,e.message]

def probe (text : String) : IO Lean.Json := do
  let .ok data := Json.parse text | throw (IO.userError "invalid signature test")
  let result := keys (data.get "tuf" == .bool true) (data.get "ring")
  let ring ← match result with
    | .ok ring => pure ring
    | .error e => return error e
  let info : Info := ⟨data.text "name",data.text "version","fixture","https://example/","dependencies"⟩
  let m ← match inspect info (data.get "doc") with
    | .error e => return error e
    | .ok m => pure m
  match ← Runtime.RegistrySignature.check (data.text "node") m ring with
  | .error e => return error e
  | .ok (.error e) => return Lean.toJson [e.problem.code,e.message,e.keyId.getD "",e.signature.getD ""]
  | .ok (.ok signed) => return .arr #[.bool signed,Lean.toJson m.integrity,Lean.toJson m.resolved]

def run : IO Unit := do
  let now := Registry.ReleaseTime.millis "2020-10-01T01:00:00+01:00"
  let k : Key := ⟨"k","a2V5",some "2020-10-01T00:00:00.000Z"⟩
  unless !k.valid now && !k.valid none && k.valid (now.map (· - 1)) do
    throw (IO.userError "key expiry boundary")
  let sig : Signature := ⟨"k","aGVsbG8="⟩
  let info : Info := ⟨"p","1.0.0","node_modules/p","https://example/","dependencies"⟩
  let m : Metadata := ⟨info,none,some "digest",missingTime,[sig,sig],none⟩
  let .ok j := authorize m [k] sig | throw (IO.userError "authorized registry key")
  unless j.message == "p@1.0.0:digest" do throw (IO.userError "identity binding")
  for bad in [[],[true],[true,false],[false,true],[true,true,true]] do
    if let .ok (.ok _) := assess m [k] (bad.map Except.ok) then throw (IO.userError "unchecked results")
  let .ok (.ok true) := assess m [k] [.ok true,.ok true] | throw (IO.userError "two successful results")
  let .ok (.ok false) := assess {m with signatures := []} [k] [] | throw (IO.userError "unsigned")
  for value in ["","true","[true]","[true,0]","[true,false,true]","[{},true]"] do
    if let .ok _ := Runtime.RegistrySignature.answers 2 value.toUTF8 then
      throw (IO.userError "malformed verifier response")

end Tests.RegistrySignature
