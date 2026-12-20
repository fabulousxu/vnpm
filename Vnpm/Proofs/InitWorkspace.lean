import Vnpm.Package.Init.Workspace
import Vnpm.Proofs.Object

namespace Vnpm.Package.Init

open Config Lifecycle Workspaces

theorem workspacePlan_forbidden (cfg : Layers) (root : String) (filters : List String) :
    workspacePlan cfg root filters = .forbidden ↔
      Policy.checkWorkspace cfg filters ∧ Policy.projectConflict cfg := by
  unfold workspacePlan
  split
  · simp_all
  · split <;> simp_all

theorem workspacePlan_paths {cfg : Layers} {root : String} {filters dirs : List String} {includeRoot : Bool}
    (h : workspacePlan cfg root filters = .templates includeRoot dirs) :
    includeRoot = cfg.flag "include-workspace-root" ∧ dirs = filters.map (Path.absolute root) ∧
      (cfg.flag "workspaces-update" = false ∨ filters = []) := by
  unfold workspacePlan at h
  split at h
  · contradiction
  · split at h
    · contradiction
    · cases h
      simp_all
      grind

theorem workspacePlan_update (cfg : Layers) (root : String) (filters dirs : List String) (includeRoot : Bool) :
    workspacePlan cfg root filters = .needsReify includeRoot dirs ↔
    ¬(Policy.checkWorkspace cfg filters ∧ Policy.projectConflict cfg) ∧
      cfg.flag "workspaces-update" ∧ filters ≠ [] ∧
      includeRoot = cfg.flag "include-workspace-root" ∧ dirs = filters.map (Path.absolute root) := by
  unfold workspacePlan
  split
  · simp_all
  · split <;> simp_all <;> grind

theorem covered_iff (members : List Member) (dir : String) :
    covered members dir ↔ ∃ m ∈ members, m.path = dir := by
  simp [covered]

theorem addWorkspace_append {pkg updated : Json} {old : List Json} {rel : String}
    (declared : pkg.get "workspaces" = .arr old) (ok : addWorkspace pkg rel = .ok updated) :
    updated.get? "workspaces" = some (.arr (old ++ [.str (rel.replace "\\" "/")])) := by
  unfold addWorkspace at ok
  simp only [declared] at ok
  cases v : Update.validateWorkspaces (.arr (old ++ [.str (rel.replace "\\" "/")])) with
  | error err => simp [v, bind, Except.bind, pure, Except.pure] at ok
  | ok _ =>
    simp [v, bind, Except.bind, pure, Except.pure] at ok
    cases ok
    exact Json.get_set _ _ _

end Vnpm.Package.Init
