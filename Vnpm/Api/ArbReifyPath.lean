import Vnpm.Api.ArbDecision
import Vnpm.Install.BinLinks

namespace Vnpm.Api.ArbReifyPath
open ArbDecision Install

def outside : Error :=
  {code := "EUNSAFEPATH", message := "Expected a project installation path"}

def entry (path : String) :=
  BinLinks.safe path && (path.splitOn "/").dropLast.contains "node_modules"

/-- Both operands are project-relative. A directory must never move onto
    itself or over an ancestor, even on the collision retry. -/
def inside (child parent : String) :=
  child == parent || child.startsWith (parent ++ "/")

def pair (src dst : String) :=
  entry src && entry dst && !inside src dst && !inside dst src

def retry : Tree String String :=
  .ask "missing" (.ask "retried" (.leaf "ignore") (.leaf "again"))
    (alternatives [["exists"],["nonempty"]] (.leaf "replace") (.leaf "throw"))

/-- Register the first directory made by this walk immediately. An
    EEXIST from a concurrent creator is usable only after another
    directory check. It never grants ownership for rollback. -/
def creation : Tree String String :=
  .ask "created" (.ask "first" (.leaf "record") (.leaf "continue"))
    (.ask "exists" (.ask "directory" (.leaf "continue") (.leaf "blocked")) (.leaf "throw"))

def rules : Json := .obj [
  ("creation",creation.encode id Json.str),
  ("retry",retry.encode id Json.str), ("code",.str outside.code), ("message",.str outside.message),
  ("required",.str "`source` and `destination` file required")]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "entry",.str path] => if entry path then .ok .null else .error outside
  | .arr [.str "pair",.str src,.str dst] => if pair src dst then .ok .null else .error outside
  | _ => .error invalid

end Vnpm.Api.ArbReifyPath
