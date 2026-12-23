import Vnpm.Api.ArbDecision
import Vnpm.Lockfile.Hidden
import Vnpm.Install.Isolated.Layout

namespace Vnpm.Api.ArbReifyLinked
open ArbDecision

def exclude := anyOf [["known"],["absent"],["link","store","missing"],["link","mismatch"]]
def redirect := anyOf [["link","present"]]
def includeNode := anyOf [["physical"]]

def rules : Json := .obj [
  ("exclude",exclude.encode id Json.bool),("redirect",redirect.encode id Json.bool),
  ("include",includeNode.encode id Json.bool), ("store",.str "file:.store/"),
  ("version",.num Lockfile.defaultVersion), ("file",.str "node_modules/.package-lock.json")]

def container (loc : String) : Json :=
  ((Lockfile.Hidden.store? (loc.replace "\\" "/")).map Json.str).getD .null

def plan : Json → Result
  | .null => .ok rules
  | .str loc => .ok (container loc)
  | _ => .error invalid

end Vnpm.Api.ArbReifyLinked
