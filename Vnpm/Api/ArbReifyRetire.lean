import Vnpm.Api.ArbReview
import Vnpm.Runtime.Retirement

namespace Vnpm.Api.ArbReifyRetire
open ArbDecision Install

def actions := [Action.change.label,Action.remove.label]
def retire := anyOf [["change"],["remove"]]
def report := anyOf [["strict"]]
def outcome : Tree String String :=
  .ask "failures" (.leaf "aggregate") (.leaf "original")

def details (name reason : String) := "  " ++ name ++ ": " ++ reason

def message (errors : List String) :=
  String.intercalate "\n" (["Failed to restore the previous installation:"] ++ errors ++
    ["Fix these errors, then run the install again to repair node_modules."])

def rules : Json := .obj [
  ("actions",.arr (actions.map Json.str)), ("retire",retire.encode id Json.bool),
  ("report",report.encode id Json.bool), ("outcome",outcome.encode id Json.str),
  ("strict",ArbReview.rules.get "code"), ("code",.str "EREIFYROLLBACK"),
  ("moves",.str "moves"), ("timer",.str "reify:retireShallow"),
  ("undo",.str "reify:rollback:retireShallow"),
  ("restore",.str "Failed to restore "), ("remove",.str "Failed to remove ")]

def line : Json → Option String
  | .arr [.str name,.str reason] => some (details name reason)
  | _ => none

def plan : Json → Result
  | .null => .ok rules
  | .arr (head :: rest) => do
    let some rows := (head :: rest).mapM line | throw invalid
    return .str (message rows)
  | _ => .error invalid

end Vnpm.Api.ArbReifyRetire
