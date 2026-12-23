import Vnpm.Api.ArbDecision
import Vnpm.Resolver.Requests

namespace Vnpm.Api.ArbIdealAdd
open ArbDecision

def tag := anyOf [["raw","tag"]]
def lookup := anyOf [["unnamed"],["tag"]]
def root := anyOf [["project"],["workspace"]]
def bypassAge := anyOf [["before","excluded"]]
def rewrite : Tree String String :=
  .ask "file" (.leaf "relative") (.ask "directory" (.leaf "realpath") (.leaf "keep"))

def pin (name version : String) := name ++ "@" ++ version
def localSpec (path : String) := "file:" ++ path

def rules : Json := .obj [
  ("tag",tag.encode id Json.bool), ("lookup",lookup.encode id Json.bool),
  ("root",root.encode id Json.bool), ("bypassAge",bypassAge.encode id Json.bool),
  ("rewrite",rewrite.encode id Json.str)]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "pin",.str name,.str version] => .ok (.str (pin name version))
  | .arr [.str "local",.str path] => .ok (.str (localSpec path))
  | _ => .error invalid

end Vnpm.Api.ArbIdealAdd
