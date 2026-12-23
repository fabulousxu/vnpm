import Vnpm.Api.ArbRebuildScript
import Vnpm.Api.ArbReifyLinked
import Vnpm.Lifecycle.Reify

namespace Vnpm.Api.ArbReifyFinish
open ArbDecision

def remove := anyOf [["present","owned"]]
def reconcile := anyOf [["diff","filtered","ordinary"]]
def action : Tree String String :=
  .ask "selected" (.leaf "keep")
    (.ask "present" (.ask "linked" (.leaf "target")
      (requireAll ["link","idealLink","same"] (.leaf "keep") (.leaf "restore"))) (.leaf "detach"))
def cache := anyOf [["local","write"]]
def hooks := anyOf [["write","enabled","diff","changed"]]

def rules : Json := .obj [
  ("remove",remove.encode id Json.bool), ("reconcile",reconcile.encode id Json.bool),
  ("action",action.encode id Json.str), ("cache",cache.encode id Json.bool),
  ("hooks",hooks.encode id Json.bool), ("events",.arr (Lifecycle.Reify.changes.map Json.str)),
  ("stdio",ArbRebuildScript.rules.get "stdio"), ("timer",.str "reify:run:"),
  ("phase",.str "reify"), ("file",ArbReifyLinked.rules.get "file"),
  ("version",ArbReifyLinked.rules.get "version")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbReifyFinish
