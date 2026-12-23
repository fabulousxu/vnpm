import Vnpm.Api.ArbDecision
import Vnpm.Graph.Location

namespace Vnpm.Api.ArbNodeRoot
open ArbDecision

def detach := anyOf [["parent","foreign"]]
def insert := anyOf [["child","different"]]
def adoptFs := requireAll ["below","different","orphan"]
  (anyOf [["missing"],["here"],["closer"]]) (.leaf false)
def adopt : Tree String String :=
  alternatives [["ordinary"],["fs"]] (.ask "link" (.leaf "release")
    (.ask "ordinary" (.leaf "child") (.leaf "fsChild"))) (.leaf "keep")
def counterpart : Tree String String :=
  .ask "link" (.leaf "target") (.ask "otherLink" (.leaf "attach") (.leaf "duplicate"))
def reload := anyOf [["unresolved"],["foreign"]]
def moveTarget := anyOf [["link","original","lost","otherRoot"]]
def byRoot := anyOf [["noParent","noFs"]]

def rules : Json := .obj [
  ("detach",detach.encode id Json.bool), ("insert",insert.encode id Json.bool),
  ("adoptFs",adoptFs.encode id Json.bool), ("adopt",adopt.encode id Json.str),
  ("counterpart",counterpart.encode id Json.str), ("reload",reload.encode id Json.bool),
  ("moveTarget",moveTarget.encode id Json.bool), ("byRoot",byRoot.encode id Json.bool),
  ("parentLink",.str "assigning parentage to link"),
  ("foreign",.str "inventory contains node from other root"),
  ("duplicate",.str "duplicate node in root setter")]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "child",.str location,.str name] => .ok (.str (Graph.Location.dependency location name))
  | _ => .error invalid

end Vnpm.Api.ArbNodeRoot
