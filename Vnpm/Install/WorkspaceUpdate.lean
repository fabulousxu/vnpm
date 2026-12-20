import Vnpm.Install.Options
import Vnpm.Lifecycle.Policy

namespace Vnpm.Install.WorkspaceUpdate

open Config Resolver Lifecycle

/-- Unlike an explicit update command, only strict workspace reification
    reads the project policy before init or version begins writing files. -/
def forbidden (cfg : Layers) (names : List String) :=
  Policy.checkWorkspace cfg names && Policy.projectConflict cfg

structure Plan where
  change : Requests.Change
  save : Bool

/-- Request a targeted update, leaving the diff unfiltered. A newly
    installed workspace can need siblings absent from node_modules. -/
def plan (cfg : Layers) (names : List String) : Option Plan :=
  if cfg.flag "workspaces-update" && !names.isEmpty then
    some ⟨{update := names, saveType := saveType cfg, saveBundle := cfg.flag "save-bundle"}, save cfg "update"⟩
  else none

end Vnpm.Install.WorkspaceUpdate
