import Vnpm.Lifecycle.Policy
import Vnpm.Package.Normalize
import Vnpm.Config.WorkspaceSelection

namespace Vnpm.Package.Init

open Config Workspaces Lifecycle

inductive WorkspacePlan where
  | forbidden
  | needsReify (root : Bool) (paths : List String)
  | templates (root : Bool) (paths : List String)
  deriving Repr, BEq

def workspacePlan (cfg : Layers) (root : String) (filters : List String) : WorkspacePlan :=
  if Policy.checkWorkspace cfg filters && Policy.projectConflict cfg then .forbidden
  else if cfg.flag "workspaces-update" && !filters.isEmpty then
    .needsReify (cfg.flag "include-workspace-root") (filters.map (Path.absolute root))
  else .templates (cfg.flag "include-workspace-root") (filters.map (Path.absolute root))

def addWorkspace (pkg : Json) (relative : String) : Except Query.Error Json := do
  let old := pkg.get "workspaces"
  let value := Json.str (relative.replace "\\" "/")
  let items ← match old with
    | .arr xs => pure xs
    | .str s => pure (s.toList.map fun c => Json.str (String.singleton c))
    | _ =>
      if Update.truthy old then throw ⟨"", "(pkgJson.content.workspaces || []) is not iterable"⟩
      else pure []
  let next := Json.arr (items ++ [value])
  Update.validateWorkspaces next
  return pkg.set "workspaces" next

def covered (members : List Member) (dir : String) : Bool :=
  members.any (·.path == dir)

end Vnpm.Package.Init
