import Vnpm.Api.ArbWorkspaceMap
import Vnpm.Graph.Ancestors

namespace Vnpm.Api.ArbActualPaths
open Config

/-- The immediate child scan omits hidden packages, including retired
    scoped packages. An ancestor search uses the full directory instead. -/
def visible (name : String) : Bool :=
  if name.startsWith "." then false else
  match name.splitOn "/" with
  | scope :: first :: _ => !(scope.startsWith "@" && scope.length > 1 && first.startsWith ".")
  | _ => true

def names (direct : Bool) (entries : List String) : List String :=
  (entries.map (·.replace "\\" "/")).filter fun key => !direct || visible key

/-- Both paths are resolved by the host. Start at dirname, including
    dirname("/") = "/". The bounded walk shares the CLI lookup order. -/
def parents (root : Option String) (path : String) : List String :=
  if path == "/" then ["/"] else
    match root with
    | none => (Path.ancestors path).tail
    | some top => Graph.Ancestors.directories top path

def plan : Json → Result
  | .null => .ok (.obj [("scope",.str "@"), ("installed",.str "node_modules")])
  | .arr [.str "names",.bool direct,.arr values] => do
    let some entries := values.mapM Json.string? | throw invalid
    return ArbWorkspaceMap.strings (names direct entries)
  | .arr [.str "parents",.null,.str path] =>
    .ok (ArbWorkspaceMap.strings (parents none path))
  | .arr [.str "parents",.str root,.str path] =>
    .ok (ArbWorkspaceMap.strings (parents (some root) path))
  | _ => .error invalid

end Vnpm.Api.ArbActualPaths
