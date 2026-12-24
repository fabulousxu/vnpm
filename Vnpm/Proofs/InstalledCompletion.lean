import Vnpm.Commands.InstalledCompletion
import Vnpm.Proofs.Scalars

namespace Vnpm.Completion.Deep

open Graph

theorem visible_number (bound : Decimal) (depth : Nat) :
    visible (.number bound) depth = true ↔
      ((depth : Int) - 1) * 10 ^ bound.exponent ≤ bound.mantissa := by
  have lt : Decimal.lt bound (.fromInt ((depth : Int) - 1)) = true ↔
      bound.mantissa < ((depth : Int) - 1) * 10 ^ bound.exponent := by
    change bound < Decimal.fromInt _ ↔ _
    rw [Decimal.lt_exact]
    simp [Decimal.fromInt]
  simp [visible,← Bool.not_eq_true,lt]

theorem visible_monotone (bound : Config.Value) {a b : Nat}
    (less : a ≤ b) (shown : visible bound b) : visible bound a := by
  cases bound <;> try exact shown
  case number n =>
    rw [visible_number] at shown ⊢
    exact Int.le_trans (Int.mul_le_mul_of_nonneg_right (by omega)
      (Int.le_of_lt (Int.pow_pos (by decide)))) shown
  all_goals
    simp [visible] at shown ⊢
    omega

theorem entry_iff (t : Tree) (bound : Config.Value) (n : Node) (e : Entry) :
    entry? t bound n = some e ↔ n.location ≠ "" ∧ visible bound (Resolver.depth t n) ∧
      e = ⟨Resolver.depth t n, n.name, Collate.key n.name⟩ := by
  rw [entry?]
  by_cases root : n.location = ""
  · simp [Node.isRoot,root]
  · by_cases seen : visible bound (Resolver.depth t n) = true
    · simp [Node.isRoot,root,seen]
      exact eq_comm
    · simp [Node.isRoot,root,seen]

theorem names_iff (t : Tree) (bound : Config.Value) (name : String) :
    name ∈ names t bound ↔ ∃ n ∈ t.all, n.location ≠ "" ∧
      visible bound (Resolver.depth t n) ∧ n.name = name := by
  simp only [names,List.mem_map,List.mem_mergeSort,List.mem_filterMap,entry_iff]
  constructor
  · rintro ⟨_, ⟨n,hn,root,shown,rfl⟩,eq⟩
    exact ⟨n,hn,root,shown,eq⟩
  · rintro ⟨n,hn,root,shown,eq⟩
    exact ⟨_,⟨n,hn,root,shown,rfl⟩,eq⟩

theorem shallower_first (a b : Entry) (lt : a.depth < b.depth) :
    before a b = true ∧ before b a = false := by
  simp [before, Nat.ne_of_lt lt, (Nat.ne_of_lt lt).symm, lt, Nat.not_lt_of_le (Nat.le_of_lt lt)]

theorem global_iff (fragment name : String) (globals locals : List String) :
    name ∈ combine true fragment globals locals ↔ name ∈ globals := by
  simp [combine]

theorem local_iff (name : String) (globals locals : List String) :
    name ∈ combine false "" globals locals ↔
      (∃ g ∈ globals, g ++ ",-g" = name) ∨ name ∈ locals := by
  simp [combine]

theorem array_prefix (fragment g : String) (gs locals : List String) (typed : fragment ≠ "") :
    combine false fragment (g :: gs) locals = [] := by
  simp [combine,typed]

theorem mixed_count (globals locals : List String) :
    (combine false "" globals locals).length = globals.length + locals.eraseDups.length := by
  simp [combine]

theorem names_nodup (globals locals : List String) (fragment : String) :
    (combine true fragment globals locals).Nodup ∧ (combine false fragment [] locals).Nodup := by
  have loop (xs seen : List String) (distinct : seen.Nodup) :
      (List.eraseDupsBy.loop (· == ·) xs seen).Nodup := by
    induction xs generalizing seen with
    | nil => exact (List.reverse_perm seen).nodup_iff.mpr distinct
    | cons x xs ih =>
      rw [List.eraseDupsBy.loop]
      split
      · exact ih _ distinct
      · rename_i absent
        apply ih
        rw [List.nodup_cons]
        simp at absent
        exact ⟨fun member => absent x member rfl, distinct⟩
  have unique (xs : List String) : xs.eraseDups.Nodup := loop xs [] (by simp)
  simp [combine,unique]

end Vnpm.Completion.Deep
