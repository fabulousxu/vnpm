import Vnpm.Api.ArbReifyUnpack
import Vnpm.Api.ArbGather
import Vnpm.Api.ArbIdealTasks

namespace Vnpm.Api.ArbReifyBundles
open ArbDecision

def owner := anyOf [["node","dependency","declared","nonempty"]]
def active := anyOf [["attached","nonRoot","keep"]]
def payload := anyOf [["id"]]

/-- Empty groups still contribute to pruning if owners were discovered
    before a shallower archive displaced a deeper package. -/
def phase : Tree String String :=
  .ask "past" (.ask "none" (.leaf "finish") (.leaf "prune"))
    (.ask "work" (.leaf "load") (.leaf "advance"))

def rules : Json := .obj [
  ("owner",owner.encode id Json.bool), ("active",active.encode id Json.bool),
  ("payload",payload.encode id Json.bool), ("phase",phase.encode id Json.str),
  ("timer",.str "reify:loadBundles"), ("max",.str "maxBundleDepth")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbReifyBundles
