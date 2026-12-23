import Vnpm.Api.ArbPatches
import Vnpm.Api.ArbDecision
import Vnpm.Runtime.PatchApply

namespace Vnpm.Api.ArbReifyPatch
open ArbDecision Runtime.PatchApply

def action : Tree String String :=
  .ask "internal" (.leaf "throw") (.ask "ignore"
    (.ask "store" (.leaf "reject") (.leaf "clear")) (.leaf "throw"))
def rules : Json := .obj [("action",action.encode id Json.str)]

def issue (name path : String) (error : Graph.Error) : Api.Error :=
  ArbPatches.failure error [("path",.str path),("node",.str name)]

def verify (name path : String) (expected : Option String) (actual : String) : Result :=
  if expected == some actual then .ok .null else .error (issue name path (mismatch path))

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "missing",.str name,.str path] =>
    .error (issue name path (Resolver.Patches.missing path))
  | .arr [.str "verify",.str name,.str path,.null,.str actual] => verify name path none actual
  | .arr [.str "verify",.str name,.str path,.str expected,.str actual] =>
    verify name path (some expected) actual
  | .arr [.str "reject",.str name,.str path] => .error (issue name path (linked name))
  | .arr [.str "clear",.str name,.str path,.str reason] =>
    .ok (.arr [.str (reasonLine name path reason),.str (unsynced name)])
  | _ => .error invalid

end Vnpm.Api.ArbReifyPatch
