import Vnpm.Api.ArbDecision
import Vnpm.Install.Diff

namespace Vnpm.Api.ArbReifyTrees
open ArbDecision

def complete : Tree String String := .ask "lockOnly" (.leaf "lock") (.leaf "dry")
def keep := anyOf [["empty"],["nested"],["edge"],["explicit"]]
def includeRoot := anyOf [["disabled"],["include","named"]]
def namedGlobal := anyOf [["global","requested"]]
def fromRoot := anyOf [["ordinary","target"]]

def schedule : Tree String String :=
  .ask "lockOnly" (.leaf "ideal")
    (.ask "global" (.leaf "serial") (.leaf "concurrent"))

def rules : Json := .obj [
  ("complete",complete.encode id Json.str), ("keep",keep.encode id Json.bool),
  ("schedule",schedule.encode id Json.str), ("includeRoot",includeRoot.encode id Json.bool),
  ("namedGlobal",namedGlobal.encode id Json.bool), ("fromRoot",fromRoot.encode id Json.bool),
  ("load",.str "reify:loadTrees"), ("diff",.str "reify:diffTrees")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbReifyTrees
