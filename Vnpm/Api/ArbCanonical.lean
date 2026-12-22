import Vnpm.Api.Protocol
import Vnpm.Package.Extensions

namespace Vnpm.Api.ArbCanonical

open Package.Extensions

/-- Only lone-surrogate keys need to cross the boundary as explicit
    UTF-16 code units. Standard names retain their Lean String form. -/
def code : Json → Option Nat
  | .num n => do
    let value ← n.render.toNat?
    guard (value < 65536)
    return value
  | _ => none

def property : Json → Option (List Nat × String)
  | .str key => some (Utf16.units key, Json.quote key)
  | .arr [.arr raw,.str escaped] => do
    return (← raw.mapM code,escaped)
  | _ => none

def combine (key : List Nat × String) (value : Option String) : Entry :=
  (key.1, key.2 ++ ":" ++ value.getD "undefined")

def array (items : List (Option String)) : String :=
  "[" ++ String.intercalate "," (items.map (·.getD "")) ++ "]"

/-- Leaf strings are the results of JSON.stringify on JS primitives only.
    Absence is distinct from a JSON null, including holes in arrays. -/
def encode (j : Json) : Except Error (Option String) := do
  match j with
  | .null => return none
  | .str s => return some s
  | .arr [.str "array",.arr items] =>
    let values ← items.attach.mapM fun p => encode p.val
    return some (array values)
  | .arr [.str "object",.arr items] =>
    let entries ← items.attach.mapM fun p => do
      match _h : p.val with
      | .arr [name,item] =>
        let some key := property name | throw invalid
        return combine key (← encode item)
      | _ => throw invalid
    return some (renderFields entries)
  | _ => throw invalid
termination_by sizeOf j
decreasing_by
  · have := List.sizeOf_lt_of_mem p.property
    simp_all
    omega
  · have := List.sizeOf_lt_of_mem p.property
    rw [_h] at this
    simp_all
    omega

def stringify (j : Json) : Result := do
  let out ← encode j
  return (out.map Json.str).getD .null

end Vnpm.Api.ArbCanonical
