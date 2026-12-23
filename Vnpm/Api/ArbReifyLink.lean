import Vnpm.Api.ArbReifyPath
import Vnpm.Install.Materialize

namespace Vnpm.Api.ArbReifyLink
open ArbDecision Install

def skip := anyOf [["force"],["seen"]]
def valid : Tree String Bool := .ask "exists" (.ask "directory" (.leaf true) (.leaf false)) (.leaf true)
def save := anyOf [["strict","enabled","policy","fresh"]]
def edge := anyOf [["root","override"]]
def overridden := anyOf [["edge"],["root","target","entry","named"]]
def route : Tree String String :=
  requireAll ["local","overridden"] (.ask "file" (.leaf "override") (.leaf "stored")) (.leaf "relative")

def rules : Json := .obj [
  ("skip",skip.encode id Json.bool), ("valid",valid.encode id Json.bool),
  ("save",save.encode id Json.bool), ("edge",edge.encode id Json.bool),
  ("overridden",overridden.encode id Json.bool), ("route",route.encode id Json.str),
  ("warning",.str "Removing non-directory"), ("type",.str "junction"), ("file",.str "file:")]

def modules (path : String) :=
  BinLinks.safe path && (path.splitOn "/").getLast? == some "node_modules"

/-- The last node_modules component is the parent of the slot. An
    isolated store link may have a graph identifier unrelated to its
    directory name, so validate the path's own package name. -/
def slot (path : String) :=
  ArbReifyPath.entry path &&
    Package.Name.validOld (String.intercalate "/"
      ((path.splitOn "/").reverse.takeWhile (· != "node_modules")).reverse)

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "modules",.str path] =>
    if modules path then .ok .null else .error ArbReifyPath.outside
  | .arr [.str "slot",.str path] =>
    if slot path then .ok .null else .error ArbReifyPath.outside
  | .arr [.str "override",.str dir,.str root,.str path] =>
    .ok (.str (Materialize.relativeOverride dir root path))
  | _ => .error invalid

end Vnpm.Api.ArbReifyLink
