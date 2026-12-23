import Vnpm.Api.ArbDecision
import Vnpm.Install.Isolated.Layout

namespace Vnpm.Api.ArbIsolatedTree
open ArbDecision Install.Isolated

def bundle := anyOf [["target","listed"]]
def copyParent := anyOf [["dependency","ordinary"]]
def owner : Tree String String :=
  .ask "external" (.leaf "store") (.ask "project" (.leaf "root") (.leaf "workspace"))

def groups := edgeGroups "localDependencies" "externalDependencies" "externalOptionalDependencies"
def descriptor (row : String × Bool × Bool) :=
  Json.arr [.str row.1,.bool row.2.1,.bool row.2.2]

def rules : Json := .obj [
  ("bundle",bundle.encode id Json.bool),("copyParent",copyParent.encode id Json.bool),
  ("owner",owner.encode id Json.str), ("groups",.arr (groups.map descriptor)),
  ("root",.str "root"),("modules",.str "node_modules")]

/-- Construct locations on a synthetic tree. Permission to write a file
    is a separate check, even when a path belongs to this inventory. -/
def store (key name : String) :=
  let dest := Graph.Location.dependency (base key) name
  Json.arr [.str (Graph.Location.join (base key) "node_modules"),.str dest,.str (storeRef dest)]

def member (declared : Bool) (loc name : String) :=
  Json.arr [.str (Graph.Location.dependency (memberParent declared loc) name),.bool (!declared)]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "store",.str key,.str name] => .ok (store key name)
  | .arr [.str "member",.bool declared,.str loc,.str name] => .ok (member declared loc name)
  | _ => .error invalid

end Vnpm.Api.ArbIsolatedTree
