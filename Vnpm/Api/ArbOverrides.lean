import Vnpm.Api.ArbGather
import Vnpm.Api.ArbValidity
import Vnpm.Graph.OverrideSet

namespace Vnpm.Api.ArbOverrides

open Graph.OverrideSet

abbrev Observation := Nat × Nat

def positions (keys : List Observation) : List Nat :=
  (nearest (fun (x : Observation × Nat) => x.1.1) (fun x => x.1.2) {} keys.zipIdx).map Prod.snd

def observation : Json → Option Observation
  | .arr [a,b] => do return (← ArbGather.number a, ← ArbGather.number b)
  | _ => none

def comparator (text : String) : String :=
  let terms := (text.splitOn "||").flatMap (SemVer.Range.tokens · false false)
  (terms.find? fun s => (SemVer.Range.parse s).isNone).getD text

def intersection (left right : String) : Result := do
  match overlaps left right with
  | .ok yes => return .bool yes
  | .error _ =>
    let bad := if (SemVer.Range.parse left).isNone then left else right
    throw {name := "TypeError", message := "Invalid comparator: " ++ comparator bad}

def comparable (kind : String) := kind == "range" || kind == "version"

def conflicts (a b : String) : Bool :=
  match overlaps a b with
  | .ok shared => !shared
  | .error _ => false

def code : Selection → String
  | .first => "first"
  | .second => "second"
  | .incompatible => "conflict"
  | .ancestor => "common"

/-- The host stops testing parents as soon as it observes containment.
    Siblings need a separate conflict check before looking up an ancestor. -/
def choice (inside outside conflict : Bool) : Json :=
  .str (code (select inside outside (fun _ => conflict)))

def plan : Json → Result
  | .arr [.str "visible",.arr rows] => do
    let some keys := rows.mapM observation | throw invalid
    return ArbGather.indices (positions keys)
  | .arr [.str "foreign",.str rule] => .ok (ArbValidity.foreignVersion rule false)
  | .arr [.str "version",.str version,.str rule] => .ok (.bool (matchesVersion version rule))
  | .arr [.str "intersection",.str a,.str b] => intersection a b
  | .arr [.str "conflict",.str ka,.str a,.str kb,.str b] =>
    .ok (.bool (comparable ka && comparable kb && conflicts a b))
  | .arr [.str "select",.bool inside,.bool outside,.bool conflict] =>
    .ok (choice inside outside conflict)
  | _ => .error invalid

end Vnpm.Api.ArbOverrides
