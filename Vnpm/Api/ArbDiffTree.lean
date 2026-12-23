import Vnpm.Api.ArbDecision
import Vnpm.Api.ArbGather
import Vnpm.Install.Diff

namespace Vnpm.Api.ArbDiffTree
open ArbDecision Install

def rootLink := anyOf [["node","root","link"]]
def present := anyOf [["actual"],["ideal"]]
def graft := anyOf [["actual","bundled","nonempty"]]
def route : Tree String String := .ask "changed"
  (.ask "removed" (.leaf "remove") (.leaf "change")) (.leaf "flatten")
def merge := ["leaves","unchanged","removed"]

def rules : Json := .obj [
  ("rootLink",rootLink.encode id Json.bool), ("present",present.encode id Json.bool),
  ("graft",graft.encode id Json.bool), ("route",route.encode id Json.str),
  ("remove",.str Action.remove.label), ("merge",.arr (merge.map Json.str))]

/-- Path keys retain host identity, including non-string keys. Each
    sibling map already contains just the last value for each key. -/
def order (left right : List Nat) : List Nat := Diff.keys left right

def plan : Json → Result
  | .null => .ok rules
  | .arr [.arr actual,.arr ideal] => do
    let some a := actual.mapM ArbGather.number | throw invalid
    let some b := ideal.mapM ArbGather.number | throw invalid
    return ArbGather.indices (order a b)
  | _ => .error invalid

end Vnpm.Api.ArbDiffTree
