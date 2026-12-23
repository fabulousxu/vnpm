import Vnpm.Api.ArbDecision
import Vnpm.Resolver.Requests

namespace Vnpm.Api.ArbIdealRequests
open ArbDecision

def targets : Tree String String :=
  .ask "workspaces" (.ask "root" (.leaf "both") (.leaf "members")) (.leaf "project")
def nonempty := anyOf [["present","length"]]
def refresh := anyOf [["add","added"],["remove","removed"],["global"]]
def belongs := anyOf [["same"]]

def rules : Json := .obj [
  ("targets",targets.encode id Json.str), ("nonempty",nonempty.encode id Json.bool),
  ("refresh",refresh.encode id Json.bool), ("belongs",belongs.encode id Json.bool),
  ("delete",.str "DELETE"), ("timer",.str "idealTree:userRequests")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbIdealRequests
