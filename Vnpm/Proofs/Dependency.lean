import Vnpm.Graph.Dependency

namespace Vnpm.Graph.Dependency

def Unique (ds : List Dependency) := ds.Pairwise fun a b => a.key ≠ b.key

theorem attach_unique {ds : List Dependency} (h : Unique ds) (d : Dependency) :
    Unique (attach ds d) := by
  unfold attach
  split
  · exact h
  · refine List.pairwise_append.mpr ⟨h.filter _, by simp, ?_⟩
    intro a ha b hb
    obtain rfl := List.mem_singleton.mp hb
    simpa using (List.mem_filter.mp ha).2

theorem assemble_unique (declared : List Dependency) : Unique (assemble declared) := by
  suffices ∀ ds, Unique ds → Unique (declared.foldl attach ds) from this [] (by simp [Unique])
  induction declared with
  | nil => exact fun _ h => h
  | cons d tail ih => exact fun _ h => ih _ (attach_unique h d)

theorem workspace_survives {w : Dependency} (hw : w.kind = .workspace)
    (more : List Dependency) (ds : List Dependency) (hin : w ∈ ds) :
    w ∈ more.foldl attach ds := by
  induction more generalizing ds with
  | nil => exact hin
  | cons d tail ih =>
    apply ih
    unfold attach
    split
    · exact hin
    · rename_i h
      have neq : w.key ≠ d.key := by
        intro eq
        exact h (List.any_eq_true.mpr ⟨w, hin, by simp [hw, eq]⟩)
      exact List.mem_append_left _ (List.mem_filter.mpr ⟨hin, by simp [neq]⟩)

theorem new_wins (ds : List Dependency) (d : Dependency)
    (h : ∀ old ∈ ds, old.key = d.key → old.kind ≠ .workspace) :
    attach ds d = ds.filter (·.key != d.key) ++ [d] := by
  unfold attach
  split
  · rename_i h'
    obtain ⟨a, ha, test⟩ := List.any_eq_true.mp h'
    simp at test
    exact (h a ha test.1 test.2).elim
  · rfl

end Vnpm.Graph.Dependency
