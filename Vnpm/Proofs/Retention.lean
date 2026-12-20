import Vnpm.Install.Retention

namespace Vnpm.Install.Retention

open Graph

theorem immediate_child (t : Tree) (p : String) (unchanged failed : Locations) (n : Node)
    (kept : keep t p unchanged failed n = true) :
    n.parent = some p ∧ unchanged.contains n.location = true ∧ failed.contains n.location = false := by
  simp [keep] at kept ⊢
  exact ⟨kept.1.1.1.1, kept.1.1.2, kept.1.2⟩

theorem required_fatal (t : Tree) (prior : Locations) (loc : String)
    (required : (t.flagsAt loc).optional = false) : dropOnError t prior loc = none := by
  simp [dropOnError, disposable, required, guard]

theorem drop_checked (t : Tree) (prior drop : Locations) (loc : String)
    (handled : dropOnError t prior loc = some drop) :
    drop.contains loc = true ∧ ∀ x ∈ drop.toList, (t.flagsAt x).optional = true := by
  simp [dropOnError, guard, Option.bind_eq_some_iff] at handled
  refine ⟨Std.HashSet.contains_iff_mem.mpr handled.2.2.1, ?_⟩
  have all := handled.2.2.2
  rw [← Std.HashSet.all_toList] at all
  intro x hx
  have ok := List.all_eq_true.mp all x hx
  simp only [disposable, Bool.and_eq_true] at ok
  exact ok.1

theorem top_preserved (t : Tree) (failed : Locations) (n : Node)
    (top : n.parent = none) : n ∉ roots t failed := by
  simp [roots, Materialize.writable, top]

end Vnpm.Install.Retention
