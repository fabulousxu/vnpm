import Vnpm.Api.ArbDecision
import Vnpm.Graph.Location

namespace Vnpm.Api.ArbNodeMove
open ArbDecision

/-- Walk only the final components. A trailing separator is significant
    here, unlike basename or a normalized location in the inventory. -/
def suffix : List String → Option String
  | leaf :: "node_modules" :: _ => if leaf.isEmpty then none else some leaf
  | leaf :: scope :: "node_modules" :: _ =>
    if !leaf.isEmpty && scope.startsWith "@" && scope.length > 1 then some (scope ++ "/" ++ leaf)
    else none
  | _ => none

def inferred (path : String) : Json :=
  match suffix ((path.replace "\\" "/").splitOn "/").reverse with
  | none => .null
  | some name => .arr [.str (path.takeEnd name.length).toString,.str name]

def listed := anyOf [["real","path"]]
def sameParent := anyOf [["self"],["current"]]
def sameFs := anyOf [["self"],["samePath"],["current"]]
def check : Tree String String :=
  .ask "self" (.leaf "setting node to its own fsParent")
    (.ask "samePath" (.leaf "setting fsParent to same path")
      (requireAll ["initial","outside"] (.leaf "setting fsParent improperly") (.leaf "")))

def separate := anyOf [["link","target"]]

def rules : Json := .obj [
  ("listed",listed.encode id Json.bool), ("sameParent",sameParent.encode id Json.bool),
  ("sameFs",sameFs.encode id Json.bool), ("check",check.encode id Json.str),
  ("separate",separate.encode id Json.bool),
  ("stale",.str "failed to delist"), ("target",.str "cannot set target on non-Link Nodes")]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "name",.str path] => .ok (inferred path)
  | _ => .error invalid

end Vnpm.Api.ArbNodeMove
