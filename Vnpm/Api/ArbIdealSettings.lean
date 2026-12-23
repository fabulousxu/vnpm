import Vnpm.Api.ArbDecision
import Vnpm.Resolver.Requests

namespace Vnpm.Api.ArbIdealSettings
open ArbDecision Resolver.Requests

def blank := anyOf [["falsy"],["empty"]]
def globalError := anyOf [["noAdd","noRemove","noUpdate","global"]]
def updateKind : Tree String String :=
  .ask "all" (.leaf "all") (.ask "array" (.leaf "names") (.leaf "object"))
def reset := anyOf [["all"],["missing"]]
def mutate := anyOf [["add"],["remove"],["all"],["named"]]

def rules : Json := .obj [
  ("blank",blank.encode id Json.bool), ("globalError",globalError.encode id Json.bool),
  ("updateKind",updateKind.encode id Json.str), ("reset",reset.encode id Json.bool),
  ("mutate",mutate.encode id Json.bool), ("timer",.str "idealTree"),
  ("message",.str "global requires add, rm, or update option")]

def validate (update : Bool) (raw : String) (name : Option String) : Result :=
  if name != some raw then
    let e := badName update name
    .error { name := "TypeError", code := e.code, message := e.message }
  else .ok .null

def plan : Json → Result
  | .null => .ok rules
  | .arr [.bool update,.str raw,.str name] => validate update raw (some name)
  | .arr [.bool update,.str raw,.null] => validate update raw none
  | _ => .error invalid

end Vnpm.Api.ArbIdealSettings
