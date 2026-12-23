import Vnpm.Api.ArbDecision

namespace Vnpm.Api.ArbDiffScope
open ArbDecision

def accepted := anyOf [["ideal"],["actual"]]
def rootEdge : Tree String Bool :=
  .ask "destination" (anyOf [["direct"],["indirect"]]) (.leaf false)
def selectPair := anyOf [["unfiltered"],["ideal"],["actual"]]

def seeds (linked : Bool) := ["root","target","ideal","actual"] ++
  (if linked then ["dependency","dependencyTarget"] else []) ++ ["selected"]

/-- Children are pushed from left to right and popped from the right.
    Extraneous children are appended after all selections, not traversed. -/
def pushes (link : Bool) := ["ideal","actual"] ++ if link then ["target"] else []

def names (keys : List String) := Json.arr (keys.map Json.str)
def rules : Json := .obj [
  ("accepted",accepted.encode id Json.bool), ("edge",rootEdge.encode id Json.bool),
  ("include",selectPair.encode id Json.bool), ("seed",names (seeds false)),
  ("seedEdge",names (seeds true)), ("push",names (pushes false)), ("pushLink",names (pushes true)),
  ("invalid",.str "invalid filterNode: outside idealTree/actualTree")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbDiffScope
