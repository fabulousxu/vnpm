import Vnpm.Graph.OverrideSet

namespace Vnpm.Graph.OverrideSet

theorem root_ancestor (p : Path) : [] ∈ ancestry p := by
  induction p with
  | nil => simp [ancestry]
  | cons x xs ih => simp [ancestry, ih]

theorem common_both (a b : Path) : common a b ∈ ancestry a ∧ common a b ∈ ancestry b := by
  unfold common
  cases h : (ancestry b).find? (fun p => (ancestry a).contains p) with
  | none => simp [root_ancestor]
  | some p =>
    exact ⟨by simpa using List.find?_some h, List.mem_of_find?_eq_some h⟩

theorem specific_child (t : Table) (parent child : Path) (h : parent ∈ ancestry child) :
    t.specific parent child = some child := by
  simp [Table.specific, select, h]

theorem conflict_iff (t : Table) (a b : Path) :
    t.specific a b = none ↔ t.conflict a b = true := by
  unfold Table.specific select Table.conflict related
  cases (ancestry a).contains b <;> cases (ancestry b).contains a <;>
    cases t.conflictingRules a b <;> simp

theorem disjoint_witness (ctx : Package.Spec.Context) (a b : Rule) (bad : disjoint ctx a b = true) :
    ¬a.value.startsWith "$" ∧ ¬b.value.startsWith "$" ∧
    ∃ x y, ordinary? ctx a = some x ∧ ordinary? ctx b = some y ∧ x.intersects y = false := by
  unfold disjoint at bad
  split at bad
  · rename_i x y left right
    refine ⟨?_, ?_, x, y, left, right, by simpa using bad⟩
    · intro h
      simp [ordinary?, h, guard, failure] at left
    · intro h
      simp [ordinary?, h, guard, failure] at right
  · contradiction

theorem wildcard_name (r : Rule) (ctx : Package.Spec.Context) (name spec : String)
    (any : r.selector = "*") :
    r.accepts ctx name spec = .ok true ↔ r.name = name := by
  by_cases h : r.name = name <;> simp [Rule.accepts, h, any, pure, Except.pure]

end Vnpm.Graph.OverrideSet
