import Vnpm.Data.StringKeys
import Vnpm.Proofs.NameOrder

namespace Vnpm.StringKeys

theorem scan_eq (seen : Std.HashSet String) (rev names : List String)
    (covers : ∀ k, k ∈ seen ↔ k ∈ rev) :
    scan seen rev names = List.eraseDupsBy.loop (· == ·) names rev := by
  induction names generalizing seen rev with
  | nil => rfl
  | cons k ks ih =>
    have same : rev.any (k == ·) = seen.contains k := by
      apply Bool.eq_iff_iff.mpr
      simp [List.any_eq_true,← covers]
    rw [scan,List.eraseDupsBy.loop,same]
    simp only [Std.HashSet.containsThenInsert_fst, Std.HashSet.containsThenInsert_snd]
    cases h : seen.contains k with
    | false =>
      apply ih
      intro name
      simp [covers]
      rw [eq_comm (a := k)]
    | true =>
      have old : k ∈ rev := (covers k).mp (by simpa using h)
      apply ih
      intro name
      simp [covers]
      exact fun eq => eq.symm ▸ old

theorem distinct_eq (names : List String) : distinct names = names.eraseDups :=
  scan_eq {} [] names (by simp)

theorem distinct_mem (names : List String) (k : String) :
    k ∈ distinct names ↔ k ∈ names := by simp [distinct_eq]

theorem distinct_snoc (names : List String) (k : String) :
    distinct (names ++ [k]) = if k ∈ names then distinct names else distinct names ++ [k] := by
  by_cases seen : k ∈ names <;>
    simp [distinct_eq,List.eraseDups_append,List.removeAll,List.elem_eq_contains,
      List.eraseDups_cons,seen]

theorem distinct_nodup (names : List String) : (distinct names).Nodup := by
  rw [← List.reverse_reverse names]
  generalize names.reverse = xs
  induction xs with
  | nil => simp [distinct_eq]
  | cons k xs ih =>
    rw [List.reverse_cons,distinct_snoc]
    split
    · exact ih
    · rename_i fresh
      rw [List.nodup_append]
      refine ⟨ih, by simp, ?_⟩
      rintro a ha b hb eq
      rw [List.mem_singleton] at hb
      subst a b
      exact fresh ((distinct_mem _ _).mp ha)

theorem ranks_cover {names : List String} {reply : Json} {t : NameOrder.Table}
    (valid : NameOrder.table? (distinct names) reply = some t) :
    ∀ k, k ∈ t ↔ k ∈ names := fun k =>
  ((NameOrder.table_valid valid).1 k).trans (distinct_mem _ _)

end Vnpm.StringKeys
