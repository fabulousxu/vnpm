import Vnpm.Api.ArbDecision
import Vnpm.Graph.Dependency

namespace Vnpm.Api.ArbVirtualEdges
open ArbDecision

/-- Preserve category boundaries: two same-name declarations of different
    kinds cannot both be satisfied by the same outgoing edge. -/
def kinds : List Graph.Kind := [.dev,.optional,.peer,.peerOptional,.prod,.workspace]

def inspect := anyOf [["onDisk","modern"]]
def move := anyOf [["optional","defined"]]
def agree := anyOf [["found","sameKind","sameSpec"]]

def rules : Json := .obj [
  ("inspect",inspect.encode id Json.bool),("move",move.encode id Json.bool),
  ("agree",agree.encode id Json.bool),("order",.arr (kinds.map fun k => .str k.label)),
  ("workspace",.str "file:")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbVirtualEdges
