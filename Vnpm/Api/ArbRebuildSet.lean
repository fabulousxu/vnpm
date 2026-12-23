import Vnpm.Api.ArbInstallScripts

namespace Vnpm.Api.ArbRebuildSet
open ArbDecision

def skip := anyOf [["known"],["discard"],["target"]]
def expand := anyOf [["enabled","declared","nonempty"]]
def refresh := requireAll ["initial","empty"] (anyOf [["marked"],["old"]]) (.leaf false)
def native := anyOf [["enabled","noInstall","noPre"]]
def includeNode := anyOf [["bin"],["script"],["native"]]

def rules : Json := .obj [
  ("skip",skip.encode id Json.bool), ("expand",expand.encode id Json.bool),
  ("refresh",refresh.encode id Json.bool), ("native",native.encode id Json.bool),
  ("include",includeNode.encode id Json.bool), ("build",ArbInstallScripts.rules.get "build")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbRebuildSet
