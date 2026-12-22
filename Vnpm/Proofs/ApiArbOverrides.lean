import Vnpm.Api.ArbOverrides

namespace Vnpm.Api.ArbOverrides

open Graph.OverrideSet

variable {α β : Type} [BEq β] [Hashable β]

theorem nearest_order (probe write : α → β) (seen : Std.HashSet β) (xs : List α) :
    (nearest probe write seen xs).Sublist xs := by
  induction xs generalizing seen with
  | nil => exact .slnil
  | cons x xs ih =>
    rw [nearest]
    split
    · exact .cons _ (ih _)
    · exact (ih _).cons_cons _

theorem ordered_positions (xs : List Observation) :
    (positions xs).Sublist (List.range' 0 xs.length) := by
  unfold positions
  rw [← List.zipIdx_map_snd 0 xs]
  exact List.Sublist.map _ (nearest_order _ _ _ _)

theorem valid_index (xs : List Observation) (i : Nat) (used : i ∈ positions xs) :
    i < xs.length := by
  have h := (ordered_positions xs).subset used
  simpa using h

theorem positions_nodup (xs : List Observation) : (positions xs).Nodup :=
  (ordered_positions xs).nodup (List.nodup_range')

variable [LawfulBEq β]

theorem fresh (probe write : α → β) (seen : Std.HashSet β) (xs : List α)
    (y : α) (used : y ∈ nearest probe write seen xs) : probe y ∉ seen := by
  induction xs generalizing seen with
  | nil => simp [nearest] at used
  | cons x xs ih =>
    rw [nearest] at used
    split at used
    · exact ih _ used
    · rcases List.mem_cons.mp used with eq | next
      · subst y
        simpa using ‹¬ seen.contains (probe x) = true›
      · intro mem
        exact ih _ next (Std.HashSet.mem_insert.mpr (.inr mem))

/-- This also covers keys with side effects. A committed key cannot
    be probed again successfully in any later ancestor. -/
theorem shadow (probe write : α → β) (seen : Std.HashSet β) (xs : List α) :
    (nearest probe write seen xs).Pairwise (fun x y => write x ≠ probe y) := by
  induction xs generalizing seen with
  | nil => simp [nearest]
  | cons x xs ih =>
    rw [nearest]
    split
    · exact ih _
    · refine List.pairwise_cons.mpr ⟨?_, ih _⟩
      intro y mem eq
      exact fresh probe write _ xs y mem (Std.HashSet.mem_insert.mpr (.inl (by simp [eq])))

/-- For stable fields the output contains precisely the first occurrence
    of each key, including which object it came from. -/
theorem first_match (key : α → β) (seen : Std.HashSet β) (xs : List α) (k : β)
    (newKey : k ∉ seen) :
    (nearest key key seen xs).find? (fun x => key x == k) = xs.find? (fun x => key x == k) := by
  induction xs generalizing seen with
  | nil => rfl
  | cons x xs ih =>
    by_cases eq : key x = k
    · simp [nearest, eq, newKey]
    · rw [nearest]
      split
      · simpa [eq] using ih seen newKey
      · simpa [eq] using ih (seen.insert (key x)) (by simp [eq, newKey])

theorem select_conflict (a b c : Bool) :
    choice a b c = .str "conflict" ↔ a = false ∧ b = false ∧ c = true := by
  cases a <;> cases b <;> cases c <;> simp [choice, select, code]

theorem select_common (a b c : Bool) :
    choice a b c = .str "common" ↔ a = false ∧ b = false ∧ c = false := by
  cases a <;> cases b <;> cases c <;> simp [choice, select, code]

theorem conflict_witness (a b : String) (h : conflicts a b = true) :
    ∃ x y, SemVer.Range.parse a = some x ∧ SemVer.Range.parse b = some y ∧
      x.intersects y = false := by
  cases left : SemVer.Range.parse a <;> cases right : SemVer.Range.parse b <;>
    simp [conflicts,overlaps,parseRange,left,right,bind,Except.bind,pure,Except.pure,
      throw] at h ⊢
  exact h

theorem invalid_selector (a b : String) (bad : (SemVer.Range.parse b).isNone) :
    ∃ e, intersection a b = .error e ∧ e.name = "TypeError" := by
  cases left : SemVer.Range.parse a <;>
    simp [intersection,overlaps,parseRange,left,Option.isNone_iff_eq_none.mp bad,bind,Except.bind,
      pure,Except.pure,throw] <;> exact ⟨_,rfl,rfl⟩

end Vnpm.Api.ArbOverrides
