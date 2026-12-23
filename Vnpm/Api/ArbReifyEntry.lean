import Vnpm.Api.ArbReifyFinish
import Vnpm.Install.Command

namespace Vnpm.Api.ArbReifyEntry
open ArbDecision Install

def linked := anyOf [["local","linked"]]
def conflict := anyOf [["only","global"]]
def prepare := anyOf [["install","write"]]
def submit := anyOf [["enabled"]]
def original := anyOf [["stashed"]]
def filter := anyOf [["members"]]

def rules : Json := .obj [
  ("linked",linked.encode id Json.bool), ("conflict",conflict.encode id Json.bool),
  ("prepare",prepare.encode id Json.bool), ("submit",submit.encode id Json.bool),
  ("original",original.encode id Json.bool), ("filter",filter.encode id Json.bool),
  ("strategy",.str "linked"), ("code",.str Command.globalLock.code),
  ("message",.str Command.globalLock.message), ("reify",ArbReifyFinish.rules.get "phase"),
  ("timer",.str "reify:audit"), ("modules",.str "node_modules")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbReifyEntry
