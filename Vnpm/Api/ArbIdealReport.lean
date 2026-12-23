import Vnpm.Api.ArbIdealAdd
import Vnpm.Audit.RepairMessages

namespace Vnpm.Api.ArbIdealReport
open ArbDecision Audit.Repair

def active := anyOf [["report","entries"]]
def top := anyOf [["force","report","top"]]
def action : Tree String String :=
  requireAll ["outside","notWorkspace"] (.leaf "manual")
    (.ask "available" (.leaf "update") (.leaf "unavailable"))

def rules : Json := .obj [
  ("active",active.encode id Json.bool), ("top",top.encode id Json.bool),
  ("action",action.encode id Json.str)]

def notice (message : String) : Result := .ok (.arr [.str "audit",.str message])

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "age",.str a,.str b,.str version,.str cutoff,.str c,.str d] =>
    notice (Message.age a b version cutoff c d)
  | .arr [.str "bundle",.str name,.str version,.str loc,.str owner,.str v,.str path,.str hint] =>
    .ok (.arr [.str ("audit fix " ++ name ++ "@" ++ version),
      .str (Message.bundled loc owner v path hint)])
  | .arr [.str "manual",.str loc,.str name,.str range,.str path] =>
    notice (Message.manual loc name range path)
  | .arr [.str "unavailable",.str name,.str range] => notice (Message.unavailable name range)
  | .arr [.str "update",.str name,.str version,.bool major] =>
    .ok (.arr [.str "audit",.str (Message.update name version major),.str (ArbIdealAdd.pin name version)])
  | _ => .error invalid

end Vnpm.Api.ArbIdealReport
