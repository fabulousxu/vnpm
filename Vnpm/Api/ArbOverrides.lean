import Vnpm.Api.ArbDecision
import Vnpm.Api.ArbGather
import Vnpm.Api.ArbValidity
import Vnpm.Graph.OverrideSet
import Vnpm.SemVer.StrictRange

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

/-- A recursive equality method is an observable call on a live object.
    A subclass can return a value that must be forwarded without coercion. -/
inductive Equality where
  | equal | different | parents
  deriving DecidableEq, Repr

def Equality.json : Equality → Json
  | .equal => .bool true
  | .different => .bool false
  | .parents => .str "parents"

def equality : Tree String Equality :=
  .ask "same" (.leaf .equal)
    (requireAll ["present","key","value","children"]
      (.ask "parent" (.leaf .parents) (.ask "otherParent" (.leaf .different) (.leaf .equal)))
      (.leaf .different))

def child : Tree String Bool :=
  requireAll ["present","value","children"] (.leaf true) (.leaf false)

/-- Compare by range only after ruling out identity, equal structure,
    and references. Both values must be read before the first prefix test. -/
def comparePair : Tree String Bool :=
  .ask "present"
    (.ask "same" (.leaf false)
      (.ask "equal" (.leaf false)
        (.ask "reference" (.leaf false) (.ask "otherReference" (.leaf false) (.leaf true)))))
    (.leaf false)

def specificity : Tree String Selection :=
  .ask "inside" (.leaf .second)
    (.ask "outside" (.leaf .first)
      (.ask "conflict" (.leaf .incompatible) (.leaf .ancestor)))

def code : Selection → String
  | .first => "first"
  | .second => "second"
  | .incompatible => "conflict"
  | .ancestor => "common"

def policy : Json := .obj [
  ("equality",equality.encode id Equality.json), ("child",child.encode id Json.bool),
  ("comparePair",comparePair.encode id Json.bool), ("specificity",specificity.encode id (Json.str ∘ code)),
  ("node",node.encode id Json.bool), ("edge",edge.encode id Action.json),
  ("source",source.encode id Action.json), ("target",target.encode id Action.json)]

abbrev Observation := Nat × Nat

def positions (keys : List Observation) : List Nat :=
  (nearest (fun (x : Observation × Nat) => x.1.1) (fun x => x.1.2) {} keys.zipIdx).map Prod.snd

def observation : Json → Option Observation
  | .arr [a,b] => do return (← ArbGather.number a, ← ArbGather.number b)
  | _ => none

def intersection (left right : String) : Result :=
  match SemVer.Range.checkedIntersection left right with
  | .ok yes => .ok (.bool yes)
  | .error token => .error {name := "TypeError", message := "Invalid comparator: " ++ token}

def comparable (kind : String) := kind == "range" || kind == "version"

def conflicts (a b : String) : Bool :=
  match overlaps a b with
  | .ok shared => !shared
  | .error _ => false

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
