import Vnpm.Api.ArbNodeRelations
import Vnpm.Graph.Query.Outdated

namespace Vnpm.Api.ArbQueryUpdates
open ArbDecision Graph.Query.Updates

def candidate := anyOf [["dependency","public"]]
def limited := anyOf [["time","before","ordinary"]]
def released := anyOf [["published","within"]]
def rules : Json := .obj [
  ("candidate",candidate.encode id Json.bool), ("limited",limited.encode id Json.bool),
  ("released",released.encode id Json.bool)]

def parse (raw : String) : Except Error Release := do
  return ⟨raw, ← ArbNodeRelations.version "string" raw⟩

def sorted (rs : List Release) := rs.mergeSort fun a b => SemVer.cmp a.version b.version != .gt

/-- Array.sort does not invoke its comparator for a singleton. On a longer
    array the first observation is the second element against the first. -/
def versions : List String → Except Error (List String)
  | a :: b :: rest => do
    let second ← parse b
    let first ← parse a
    let tail ← rest.mapM parse
    return (sorted (first :: second :: tail)).map (·.raw)
  | xs => .ok xs

def mode : String → String
  | "any" => "any"
  | "major" | "minor" | "patch" => "diff"
  | "in-range" => "inRange"
  | "out-of-range" => "outOfRange"
  | _ => "none"

def greater (raw kind value : String) : Result := do
  let available ← parse raw
  let current ← ArbNodeRelations.version kind value
  return .bool (!(newer current [available]).isEmpty)

def transition (raw kind value : String) : Result := do
  let current ← ArbNodeRelations.version kind value
  let available ← parse raw
  return .str (change current available.version)

def edge (raw spec : String) (inside : Bool) : Result := do
  let available ← parse raw
  return .bool (!(matching spec inside [available]).isEmpty)

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "mode",.str kind] => .ok (.str (mode kind))
  | .arr [.str "versions",.arr keys] => do
    let some inputs := keys.mapM Json.string? | throw invalid
    return .arr ((← versions inputs).map Json.str)
  | .arr [.str "greater",.str raw,.str kind,.str value] => greater raw kind value
  | .arr [.str "change",.str raw,.str kind,.str value] => transition raw kind value
  | .arr [.str "edge",.str raw,.str spec,.bool inside] => edge raw spec inside
  | .arr [.str "edge",.str _,.null,.bool inside] => .ok (.bool (!inside))
  | _ => .error invalid

end Vnpm.Api.ArbQueryUpdates
