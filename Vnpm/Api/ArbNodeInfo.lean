import Vnpm.Api.ArbDecision
import Vnpm.Graph.Tree

namespace Vnpm.Api.ArbNodeInfo
open ArbDecision

def identifier (project named different : Bool) (folder name version : String) :=
  let display := if project && named then name else folder
  let alias := if !project && named && different then "npm:" ++ name ++ "@" else ""
  display ++ "@" ++ alias ++ version

/-- The host supplies path components to preserve the platform's basename
    and dirname behavior, including doubled leading separators. -/
def container (hasScope : Bool) (name leaf parent ancestor : String) : Bool :=
  let entry := if hasScope then parent ++ "/" ++ leaf else leaf
  let dir := if hasScope then ancestor else parent
  entry == name && dir == "node_modules"

def lookup : Tree String String :=
  .ask "child" (.leaf "child") (.ask "parent" (.leaf "up") (.leaf "missing"))

def globalTop : Tree String String :=
  .ask "global" (.ask "parent" (.leaf "project") (.leaf "parent")) (.leaf "global")

def rules : Json := .obj [
  ("lookup",lookup.encode id Json.str), ("global",globalTop.encode id Json.str),
  ("invalid",.str "non-string passed to Node.resolve")]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "id",.bool project,.bool named,.bool different,.str folder,.str name,.str version] =>
    .ok (.str (identifier project named different folder name version))
  | .arr [.str "container",.bool hasScope,.str name,.str leaf,.str parent,.str ancestor] =>
    .ok (.bool (container hasScope name leaf parent ancestor))
  | _ => .error invalid

end Vnpm.Api.ArbNodeInfo
