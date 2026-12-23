import Vnpm.Api.ArbDecision
import Vnpm.Resolver.Place

namespace Vnpm.Api.ArbPlaceConflict
open ArbDecision

def ownership : Tree String String → Tree String String :=
  alternatives [["workspace"],["project"]] (.leaf "mine")

def source := ownership (.ask "peer" (.leaf "scan") (.leaf "no"))
def incoming : Tree String String :=
  .ask "peer" (.leaf "entries") (ownership (.leaf "next"))
def entry := anyOf [["workspace"],["project"]]

def select : Tree String String :=
  let recovery : Tree String String := .ask "self" (.leaf "self") (.leaf "warn")
  .ask "placed" (.leaf "placed") (.ask "force" recovery (
    alternatives [["mine"],["strict"]] (.leaf "fail") recovery))

def witness := anyOf [["self","accepted"]]

def rules : Json := .obj [
  ("source",source.encode id Json.str), ("incoming",incoming.encode id Json.str),
  ("entry",entry.encode id Json.bool), ("select",select.encode id Json.str),
  ("witness",witness.encode id Json.bool), ("code",.str "ERESOLVE"),
  ("warning",.str "overriding peer dependency"), ("failure",.str "could not resolve")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbPlaceConflict
