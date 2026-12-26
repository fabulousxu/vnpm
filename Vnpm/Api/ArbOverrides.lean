import Vnpm.Api.ArbDecision
import Vnpm.Api.ArbGather
import Vnpm.Api.ArbValidity
import Vnpm.Graph.OverrideSet

namespace Vnpm.Api.ArbOverrides

open Graph.OverrideSet ArbDecision

/-- The two probes each observe node.version. A getter can produce a
    different object or throw on the second read. -/
def node : Tree String Bool :=
  .ask "sameName"
    (.ask "selector" (.leaf true) (.ask "value" (.leaf true) (.leaf false)))
    (.leaf false)

inductive Action where
  | accept | reject | raw | effective | subSpec | gitRange | fetchSpec
  deriving DecidableEq, Repr

def Action.json : Action → Json
  | .accept => .bool true
  | .reject => .bool false
  | .raw => .str "rawSpec"
  | .effective => .str "spec"
  | .subSpec => .str "subSpec"
  | .gitRange => .str "gitRange"
  | .fetchSpec => .str "fetchSpec"

/-- A wildcard wins before even reading the requested spec. The raw
    observation holds the original unmodified dependency requirement. -/
def edge : Tree String Action :=
  .ask "sameName"
    (.ask "wildcard" (.leaf .accept) (.ask "raw" (.leaf .raw) (.leaf .effective)))
    (.leaf .reject)

/-- Git without a range cannot match. Tags, paths and remote tarballs
    are accepted without attempting a semantic version comparison. -/
def target : Tree String Action :=
  .ask "git" (.ask "hasRange" (.leaf .gitRange) (.leaf .reject))
    (.ask "range" (.leaf .fetchSpec) (.ask "version" (.leaf .fetchSpec) (.leaf .accept)))

def source : Tree String Action :=
  .ask "alias" (.leaf .subSpec) target

def policy : Json := .obj [
  ("node",node.encode id Json.bool), ("edge",edge.encode id Action.json),
  ("source",source.encode id Action.json), ("target",target.encode id Action.json)]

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
  | .arr [.str "policy"] => .ok policy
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
