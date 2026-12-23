import Vnpm.Api.ArbDecision
import Vnpm.Resolver.Mutation

namespace Vnpm.Api.ArbPlacePrune
open ArbDecision

def retired := anyOf [["absent","resolved"]]
def affected := anyOf [["rejected","peer","local","clean"]]
def movable := anyOf [["lower","external","ordinary"]]
def released := anyOf [["different","clean"]]
def invalidEdge := anyOf [["resolved","invalid"]]
def exclusive := anyOf [["different","valid"]]
def prune := anyOf [["outside","different","valid"]]

def action : Tree String String :=
  .ask "removable" (.leaf "drop") (.ask "descend" (.leaf "visit") (.leaf "stop"))

def rules : Json := .obj [
  ("retired",retired.encode id Json.bool), ("affected",affected.encode id Json.bool),
  ("movable",movable.encode id Json.bool), ("released",released.encode id Json.bool),
  ("invalidEdge",invalidEdge.encode id Json.bool), ("exclusive",exclusive.encode id Json.bool),
  ("prune",prune.encode id Json.bool), ("action",action.encode id Json.str)]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbPlacePrune
