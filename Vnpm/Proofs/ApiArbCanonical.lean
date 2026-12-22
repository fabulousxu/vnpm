import Vnpm.Api.ArbCanonical

namespace Vnpm.Api.ArbCanonical
open Package.Extensions

theorem sorted_perm (xs : List Entry) : (sorted xs).Perm xs :=
  List.mergeSort_perm xs before

theorem sorted_order (xs : List Entry) :
    (sorted xs).Pairwise (fun x y => before x y = true) := by
  apply List.pairwise_mergeSort
  · simp only [before, decide_eq_true_eq]
    exact fun _ _ _ => List.le_trans
  · simp only [before, Bool.or_eq_true, decide_eq_true_eq]
    exact fun _ _ => List.le_total _ _

/-- Reordering keys cannot change the text fed to SHA-512. Object.keys
    has no duplicates. Keys on this side of the boundary are UTF-16 lists. -/
theorem renderFields_perm {xs ys : List Entry} (perm : xs.Perm ys)
    (unique : ∀ a ∈ xs, ∀ b ∈ xs, a.1 = b.1 → a = b) :
    renderFields xs = renderFields ys := by
  have ordered : sorted xs = sorted ys := by
    refine List.Perm.eq_of_pairwise ?_ (sorted_order xs) (sorted_order ys)
      ((sorted_perm xs).trans (perm.trans (sorted_perm ys).symm))
    intro a b ha hb hab hba
    apply unique a ((sorted_perm xs).mem_iff.mp ha) b
      (perm.mem_iff.mpr ((sorted_perm ys).mem_iff.mp hb))
    simp only [before, decide_eq_true_eq] at hab hba
    exact List.le_antisymm hab hba
  simp only [renderFields, ordered]

theorem property_bound (raw : List Json) (escaped : String) (key : List Nat × String)
    (ok : property (.arr [.arr raw,.str escaped]) = some key) :
    ∀ c ∈ key.1, c < 65536 := by
  simp only [property] at ok
  cases h : raw.mapM code with
  | none => simp [h] at ok
  | some units =>
    simp [h] at ok
    subst key
    induction raw generalizing units with
    | nil => simp at h; subst units; simp
    | cons j tail ih =>
      rw [List.mapM_cons] at h
      cases hj : code j with
      | none => simp [hj] at h
      | some u =>
        cases ht : tail.mapM code with
        | none => simp [hj,ht] at h
        | some rest =>
          simp [hj,ht] at h
          subst units
          intro c hc
          rcases List.mem_cons.mp hc with rfl | ht'
          · cases j <;> simp [code] at hj
            rename_i n
            cases hn : n.render.toNat? with
            | none => simp [hn] at hj
            | some x =>
              by_cases hx : x < 65536
              · simpa [show x = c by simpa [hn, guard, hx] using hj] using hx
              · simp [hn, guard, hx] at hj; contradiction
          · exact ih rest ht c ht'

theorem combine_missing (key : List Nat × String) :
    (combine key none).2 = key.2 ++ ":undefined" := by
  simp [combine, String.append_assoc]

theorem array_missing (values : List (Option String)) :
    array (none :: values) = array (some "" :: values) := by
  simp [array]

end Vnpm.Api.ArbCanonical
