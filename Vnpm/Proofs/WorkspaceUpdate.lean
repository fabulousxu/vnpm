import Vnpm.Install.WorkspaceUpdate

namespace Vnpm.Install.WorkspaceUpdate

open Config Lifecycle

theorem rejected (cfg : Layers) (names : List String) :
    forbidden cfg names ↔ cfg.flag "workspaces-update" ∧ names ≠ [] ∧
      cfg.flag "strict-allow-scripts" ∧ cfg.flag "ignore-scripts" = false ∧
      cfg.flatIgnoreScripts = false ∧ cfg.flag "dangerously-allow-all-scripts" = false ∧
      Policy.projectConflict cfg := by
  simp [forbidden,Policy.checkWorkspace,Layers.ignorePackageScripts,and_assoc]

theorem skipped (cfg : Layers) (names : List String) :
    plan cfg names = none ↔ cfg.flag "workspaces-update" = false ∨ names = [] := by
  simp [plan]
  grind

theorem targeted {cfg : Layers} {names : List String} {p : Plan}
    (h : plan cfg names = some p) :
    names ≠ [] ∧ p.change.update = names ∧ p.change.workspaces = [] ∧
      p.change.add = [] ∧ p.change.remove = [] ∧ p.change.updateAll = false ∧
      (p.save ↔ ∃ source, source ≠ Source.defaults ∧ cfg.find "save" = some (source,.flag true)) := by
  unfold plan at h
  split at h
  · rename_i enabled
    cases h
    simp at enabled
    refine ⟨enabled.2,rfl,rfl,rfl,rfl,rfl,?_⟩
    cases found : cfg.find "save" with
    | none => simp [save, Layers.flag, Layers.get, found]
    | some entry =>
      obtain ⟨source,value⟩ := entry
      simp [save, Layers.flag, Layers.get, Option.any, found]
      have explicit : (source != Source.defaults) = true ↔ source ≠ Source.defaults := by
        cases source <;> decide
      rw [explicit]
      constructor
      · rintro ⟨ok,valid⟩
        exact ⟨source,ok,rfl,valid⟩
      · rintro ⟨_,ok,rfl,valid⟩
        exact ⟨ok,valid⟩
  · contradiction

end Vnpm.Install.WorkspaceUpdate
