import Vnpm.Api.ArbReifyPath
import Vnpm.Api.ArbReifyRetire
import Vnpm.Package.Extensions

namespace Vnpm.Api.ArbReifySparse
open ArbDecision Install

def leaf : Tree String Bool :=
  alternatives [["add"],["change"]] (anyOf [["new","ordinary"]]) (.leaf false)
def obstacle := anyOf [["exists","other"]]
def cleanup := anyOf [["strict","failed"]]
def before (a b : String) := decide ((Utf16.units b).length ≤ (Utf16.units a).length)
def deepest (paths : List String) := paths.mergeSort before

def parts (path : String) : Result :=
  if ArbReifyPath.entry path then .ok (.arr ((path.splitOn "/").map Json.str))
  else .error ArbReifyPath.outside

def rules : Json := .obj [
  ("leaf",leaf.encode id Json.bool), ("obstacle",obstacle.encode id Json.bool),
  ("cleanup",cleanup.encode id Json.bool),
  ("add",.str Action.add.label), ("change",.str Action.change.label),
  ("timer",.str "reify:createSparse"), ("undo",.str "reify:rollback:createSparse"),
  ("warning",.str "Failed to remove some directories")]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "path",.str path] => parts path
  | .arr [.str "links",.arr values] => do
    let some paths := values.mapM Json.string? | throw invalid
    return .arr ((deepest paths).map Json.str)
  | _ => .error invalid

end Vnpm.Api.ArbReifySparse
