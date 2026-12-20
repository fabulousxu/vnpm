import Vnpm.Config.WorkspaceSelection

namespace Vnpm.Workspaces.Selection

theorem matching_iff (s : Selection) (members : List Member) (m : Member) :
    m ∈ s.matching members ↔ m ∈ members ∧
      (s.filters = [] ∨ ∃ f ∈ s.filters, s.accepts f m = true) := by
  unfold matching
  split
  · rename_i h
    simp [List.isEmpty_iff.mp h]
  · rename_i h
    simp [List.isEmpty_iff] at h
    simp [h, List.mem_flatMap]
    grind

theorem select_nonempty {s : Selection} {name : String} {members result : List Member}
    (h : s.select name members = .ok result) : result ≠ [] := by
  simp only [select] at h
  split at h
  · contradiction
  · rename_i nonempty
    cases h
    simpa [List.isEmpty_iff] using nonempty

theorem no_root_sound {s : Selection} {name : String} {members result : List Member}
    (disabled : s.includeRoot = false) (h : s.select name members = .ok result) :
    ∀ m ∈ result, m ∈ members := by
  simp only [select] at h
  split at h
  · contradiction
  · cases h
    simp only [apply, disabled, Bool.false_eq_true, ↓reduceIte]
    exact fun m hm => ((matching_iff s members m).mp hm).1

end Vnpm.Workspaces.Selection
