import Vnpm.Api.Archive
import Vnpm.Archive.Content

namespace Vnpm.Api.PackDigest

open Integrity

structure Plan where
  claim : Option String
  alg : Algorithm
  measure : List Algorithm
  size : Option String
  deriving Repr

def algorithm (raw : Json) : Except Api.Error Algorithm := do
  let .str label := raw | throw invalid
  let some alg := algorithms.find? (·.label == label) |
    throw {code := "ENOTSUP",message := "Unsupported digest algorithm"}
  return alg

def selected (claim : Option String) (requested : List Algorithm) : Except Api.Error Algorithm :=
  match claim with
  | some _ => Api.Archive.algorithm claim
  | none => .ok (requested.headD .sha512)

def measureList (requested : List Algorithm) (chosen : Algorithm) :=
  (requested ++ [chosen]).eraseDups

def plan : Json → Except Api.Error Plan
  | .arr [sri,.arr requested,size] => do
    let claim ← match sri with
      | .null => pure none
      | .str raw => pure (some raw)
      | _ => throw invalid
    let limit ← match size with
      | .null => pure none
      | .str raw => pure (some raw)
      | _ => throw invalid
    let requested ← requested.mapM algorithm
    let alg ← selected claim requested
    return ⟨claim,alg,measureList requested alg,limit⟩
  | _ => .error invalid

def claims (claim : Option String) := claim.toList.flatMap Integrity.parse

/-- Keep the caller's hash order, options and alternatives. Additional
    measurements are appended only for algorithms absent from the claim. -/
def extra (expected actual : List Hash) :=
  actual.filter fun h => !expected.any (·.alg == h.alg)

def display (expected actual : List Hash) :=
  Integrity.render (expected ++ extra expected actual)

def sizeError (raw : Option String) (wanted : String) (size : Nat) : Api.Error :=
  let name := (raw.map (fun s => Integrity.render (Integrity.parse s))).getD "null"
  let message := s!"stream size mismatch when checking {name}.\n  Wanted: {wanted}\n  Found: {size}"
  {code := "EBADSIZE",message,
   details := [("found",.num size),("expected",.str wanted),("sri",(raw.map Json.str).getD .null)]}

def mismatch (expected actual : List Hash) (alg : Algorithm) (size : Nat) : Api.Error :=
  let raw := Integrity.render expected
  let found := Integrity.render actual
  let alternatives := (expected.filter (·.alg == alg)).map Hash.render
  let wanted := String.intercalate "," alternatives
  let message := s!"{raw} integrity checksum failed when using {alg.label}: wanted {wanted} but got {found}. ({size} bytes)"
  {code := "EINTEGRITY",message,details := [("found",.str found),
    ("expected",.arr (alternatives.map Json.str)),("algorithm",.str alg.label),("sri",.str raw)]}

def check (p : Plan) (bytes : ByteArray) (actual : List Hash) : Wire.Reply :=
  if p.size.any (· != toString bytes.size) then
    .error (sizeError p.claim (p.size.getD "") bytes.size)
  else
    match actual.find? (·.alg == p.alg) with
    | none => .error invalid
    | some h =>
      let requested := claims p.claim
      match Vnpm.Archive.capture p.claim bytes h with
      | .error _ => .error (mismatch requested actual p.alg bytes.size)
      | .ok payload => .ok ⟨.str (display requested actual),payload.data⟩

end Vnpm.Api.PackDigest
