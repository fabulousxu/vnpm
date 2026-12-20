import Vnpm.Diff.Edit

namespace Vnpm.Diff

theorem join_tokens (parts : List String) :
    String.join (tokens parts) = String.intercalate "\n" parts := by
  induction parts with
  | nil => rfl
  | cons p ps ih =>
    cases ps with
    | nil =>
      by_cases h : p = "" <;> simp [tokens, h]
    | cons q qs =>
      rw [String.intercalate_cons_cons, ← ih]
      simp [tokens]

theorem join_lines (s : String) : String.join (lines s) = s := by
  rw [lines, join_tokens, String.toList_split_char]
  apply String.toList_inj.mp
  rw [String.toList_intercalate]
  simp [List.map_map, Function.comp_def]

theorem script_checked (a b : List String) (ignoreSpace : Bool) (budget : Nat) (edits : List Edit)
    (h : script a b ignoreSpace budget = .ok edits) :
    checks a b ignoreSpace edits = true := by
  unfold script at h
  split at h
  · contradiction
  split at h
  · cases h
    assumption
  · contradiction

theorem replay (a b : List String) (ignoreSpace : Bool) (budget : Nat) (edits : List Edit)
    (h : script a b ignoreSpace budget = .ok edits) :
    edits.filterMap Edit.old = a ∧ edits.filterMap Edit.next = b := by
  have valid := script_checked a b ignoreSpace budget edits h
  simp only [checks, Bool.and_eq_true, beq_iff_eq] at valid
  exact valid.1

theorem replay_text (a b : String) (ignoreSpace : Bool) (budget : Nat) (edits : List Edit)
    (h : script (lines a) (lines b) ignoreSpace budget = .ok edits) :
    String.join (edits.filterMap Edit.old) = a ∧ String.join (edits.filterMap Edit.next) = b := by
  obtain ⟨left, right⟩ := replay _ _ _ _ _ h
  rw [left, right, join_lines, join_lines]
  exact ⟨rfl, rfl⟩

theorem unchanged (a b : List String) (ignoreSpace : Bool) (budget : Nat) (edits : List Edit)
    (h : script a b ignoreSpace budget = .ok edits) (x y : String) (mem : Edit.keep x y ∈ edits) :
    if ignoreSpace then SemVer.trim x = SemVer.trim y else x = y := by
  have valid := script_checked a b ignoreSpace budget edits h
  have ok := List.all_eq_true.mp (Bool.and_eq_true_iff.mp valid).2 _ mem
  cases ignoreSpace <;> simpa [Edit.valid, equals] using ok

end Vnpm.Diff
