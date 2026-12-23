import Vnpm.Api.ArbDecision
import Vnpm.Resolver.Requirements

namespace Vnpm.Api.ArbIdealQueue
open ArbDecision

/-- Both a missing and an invalid optional peer are left alone in a
    read-only installation if no mutation was requested. -/
def problem := requireAll ["peerOptional","readOnly","unchanged"]
  (.leaf false) (anyOf [["missing"],["invalid"]])

def priority : Tree String String :=
  .ask "shallower" (.leaf "first") (.ask "deeper" (.leaf "last") (.leaf "path"))

/-- The queue already reflects previous comparisons until an insertion
    succeeds. A duplicate cannot invalidate the current sort. -/
def insert : Tree String String := .ask "present" (.leaf "skip") (.leaf "append")
def take : Tree String String := .ask "sorted" (.leaf "shift") (.leaf "sort")

def rules : Json := .obj [
  ("problem",problem.encode id Json.bool), ("priority",priority.encode id Json.str),
  ("insert",insert.encode id Json.str), ("take",take.encode id Json.str)]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbIdealQueue
