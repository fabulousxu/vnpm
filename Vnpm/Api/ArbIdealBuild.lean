import Vnpm.Api.ArbDecision
import Vnpm.Resolver.Ideal

namespace Vnpm.Api.ArbIdealBuild
open ArbDecision

def skip := anyOf [["seen"],["removed"]]
def bundled := anyOf [["defined","array","nonempty"]]
def openBundle := anyOf [["complete","nonRoot","resolved","bundled","active"]]
def registry : Tree String String := .ask "registry" (.leaf "registry") (.leaf "original")

def timer (location : String) := "idealTree:" ++ if location.isEmpty then "#root" else location

def rules : Json := .obj [
  ("skip",skip.encode id Json.bool), ("bundled",bundled.encode id Json.bool),
  ("open",openBundle.encode id Json.bool), ("registry",registry.encode id Json.str),
  ("start",.str "idealTree:buildDeps"), ("tracker",.str "idealTree"), ("action",.str "buildDeps"),
  ("allow",.str "all"), ("keep",.str "never")]

def plan : Json → Result
  | .null => .ok rules
  | .str location => .ok (.str (timer location))
  | _ => .error invalid

end Vnpm.Api.ArbIdealBuild
