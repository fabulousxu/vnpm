import Vnpm.Api.ArbDecision
import Vnpm.CLI.BuildLog

namespace Vnpm.Api.ArbRebuildQueue
open ArbDecision Lifecycle

def owner := anyOf [["project"],["rootTarget"],["self"],["workspace"],
  ["targetWorkspace"],["managed"],["listed"]]
def skip := anyOf [["owner"],["trash"],["link","store"],["payload"]]
def allowed : Tree String Bool :=
  .ask "all" (.leaf true)
    (.ask "payload" (.leaf false) (anyOf [["workspace"],["approved"]]))
def enqueue : Tree String Bool :=
  .ask "present" (anyOf [["bin"],["allowed"]]) (.leaf false)

def rules : Json := .obj [
  ("owner",owner.encode id Json.bool), ("skip",skip.encode id Json.bool),
  ("allowed",allowed.encode id Json.bool), ("enqueue",enqueue.encode id Json.bool),
  ("deps",.arr ((Build.events false).map Json.str)), ("links",.arr ((Build.events true).map Json.str)),
  ("timer",.str "build:queue")]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "help",.arr values] => do
    let some keys := values.mapM Json.string? | throw invalid
    return .str (CLI.BuildLog.lateHelp keys)
  | _ => .error invalid

end Vnpm.Api.ArbRebuildQueue
