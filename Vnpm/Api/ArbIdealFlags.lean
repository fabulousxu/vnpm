import Vnpm.Api.ArbDecision

namespace Vnpm.Api.ArbIdealFlags
open ArbDecision

inductive Step where
  | reset | calculate | root | prune
  deriving DecidableEq, Repr

def Step.name : Step → String
  | .reset => "reset"
  | .calculate => "calculate"
  | .root => "root"
  | .prune => "prune"

/-- Recomputing flags and removing extraneous nodes are independent.
    A populated lock can have suspect flags even without a mutation. -/
def steps (disk changed suspect prune : Bool) : List Step :=
  (if disk && changed then [.reset] else []) ++
  (if !disk || changed then [.calculate] else [.root]) ++
  (if prune && disk && (changed || suspect) then [.prune] else [])

def excluded := anyOf [["parent","dependency","outside","active"]]
def failure : Tree String String := .ask "optional" (.leaf "disable") (.leaf "throw")

def rules : Json := .obj [
  ("excluded",excluded.encode id Json.bool), ("failure",failure.encode id Json.str),
  ("timer",.str "idealTree:fixDepFlags")]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.bool d,.bool c,.bool s,.bool p] => .ok (.arr ((steps d c s p).map (Json.str ∘ Step.name)))
  | _ => .error invalid

end Vnpm.Api.ArbIdealFlags
