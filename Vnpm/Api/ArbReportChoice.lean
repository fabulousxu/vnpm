import Vnpm.Api.ArbReportItem
import Vnpm.Api.PackPick

namespace Vnpm.Api.ArbReportChoice
open ArbDecision Registry

def route : Tree String String :=
  .ask "restricted" (.ask "registry" (.leaf "choose") (.leaf "never")) (.leaf "normal")

def limited := anyOf [["cutoff","included"]]
def blocked := anyOf [["missing"],["avoid"]]
def rules : Json := .obj [
  ("route",route.encode id Json.str), ("limited",limited.encode id Json.bool),
  ("blocked",blocked.encode id Json.bool)]

inductive Stage where
  | force | unrestricted | window
  deriving Repr, BEq

def policy (stage : Stage) (opts : Pick.Options) (avoid : String) : Pick.Options :=
  match stage with
  | .force => {opts with before := none,avoid,avoidStrict := true}
  | .unrestricted => {opts with before := none,avoid}
  | .window => {opts with avoid}

def issue (stage : Stage) (doc : Json) (spec avoid : String) (opts : Pick.Options) :=
  PackPick.issue doc (policy stage opts avoid) spec

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str id,.obj doc,.str spec,.str avoid,.obj opts] => do
    let stage ← match id with
      | "force" => pure Stage.force
      | "unrestricted" => pure Stage.unrestricted
      | "window" => pure Stage.window
      | _ => throw invalid
    let settings ← PackPick.settings (.obj opts)
    return issue stage (.obj doc) spec avoid settings
  | _ => .error invalid

end Vnpm.Api.ArbReportChoice
