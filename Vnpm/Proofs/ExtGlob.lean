import Vnpm.Data.ExtGlob

namespace Vnpm.ExtGlob

theorem segment_only (e : Expr) (name : String) (ok : accepts e name) :
    name.contains '/' = false := by
  simp [accepts] at ok
  simpa using ok.1

theorem wildcard_mem (size i : Nat) (xs : List Nat) :
    i ∈ wildcard size xs ↔ (∃ start ∈ xs, start ≤ i) ∧ i ≤ size := by
  cases h : xs.min? with
  | none => simp [wildcard,List.min?_eq_none_iff.mp h]
  | some first =>
    obtain ⟨mem,least⟩ := List.min?_eq_some_iff.mp h
    rw [wildcard,h,List.mem_range'_1]
    constructor
    · intro hin
      exact ⟨⟨first,mem,hin.1⟩,by omega⟩
    · rintro ⟨⟨start,hs,le⟩,hi⟩
      have bound := least start hs
      omega

theorem negative_mem (size i : Nat) (xs blocked : List Nat) :
    i ∈ negative size xs blocked ↔
      ((∃ start ∈ xs, start ≤ i) ∧ i ≤ size) ∧ i ∉ blocked := by
  simp [negative,wildcard_mem]

theorem visit_keeps (step : List Nat → List Nat) (n : Nat) (seen front : List Nat) (i : Nat)
    (known : i ∈ seen) : i ∈ visit step n seen front := by
  induction n generalizing seen front with
  | zero => exact known
  | succ n ih =>
    simp only [visit]
    split
    · exact known
    · exact ih _ _ (List.mem_append_right _ known)

theorem visit_bound (step : List Nat → List Nat) (limit : Nat)
    (preserves : ∀ xs, (∀ i ∈ xs, i ≤ limit) → ∀ i ∈ step xs, i ≤ limit)
    (n : Nat) (seen front : List Nat)
    (hs : ∀ i ∈ seen, i ≤ limit) (hf : ∀ i ∈ front, i ≤ limit) :
    ∀ i ∈ visit step n seen front, i ≤ limit := by
  induction n generalizing seen front with
  | zero => exact hs
  | succ n ih =>
    simp only [visit]
    split
    · exact hs
    · apply ih
      · intro i mem
        rcases List.mem_append.mp mem with fresh | old
        · exact preserves _ hf i (List.mem_filter.mp fresh).1
        · exact hs i old
      · intro i mem
        exact preserves _ hf i (List.mem_filter.mp mem).1

theorem no_repeat (xs : List Nat) (n : Nat) : repeatPositions n id xs = xs := by
  cases n with
  | zero => rfl
  | succ n => simp [repeatPositions,visit]

theorem optional_keeps (input : Array Nat) (u : Bool) (xs suffix : List Nat)
    (e : Expr) (i : Nat) (mem : i ∈ xs) :
    i ∈ advance u input xs suffix (.many false e) := by
  simp only [advance,Bool.false_eq_true,ite_false,repeatPositions]
  exact visit_keeps _ _ _ _ _ mem

theorem required_first (input : Array Nat) (u : Bool) (xs suffix : List Nat)
    (e : Expr) (i : Nat) (mem : i ∈ advance u input xs suffix e) :
    i ∈ advance u input xs suffix (.many true e) := by
  simp only [advance,ite_true,repeatPositions]
  exact visit_keeps _ _ _ _ _ mem

theorem branch_iff (input : Array Nat) (u : Bool) (xs suffix : List Nat)
    (a b : Expr) (i : Nat) :
    i ∈ advance u input xs suffix (.alt a b) ↔
      i ∈ advance u input xs suffix a ∨ i ∈ advance u input xs suffix b := by
  simp [advance,unique,Std.HashSet.mem_ofList]

theorem exclude_iff (input : Array Nat) (u : Bool) (xs suffix : List Nat)
    (e : Expr) (i : Nat) :
    i ∈ advance u input xs suffix (.exclude e) ↔
      ((∃ start ∈ xs, start ≤ i) ∧ i ≤ input.size) ∧ i ∉ advance u input suffix suffix e := by
  rw [advance,negative_mem]

open Registry.NameSegment

theorem next_bound (input : Array Nat) (positions : List Nat) (test : Nat → Bool) :
    ∀ i ∈ next input positions test, i ≤ input.size := by
  intro i mem
  obtain ⟨k,_,ok⟩ := List.mem_filterMap.mp mem
  by_cases inside : k < input.size
  · simp [inside] at ok
    omega
  · simp [Array.getElem?_eq_none (by omega : input.size ≤ k)] at ok

theorem units_bound (input : Array Nat) (xs ps : List Nat)
    (h : ∀ i ∈ ps, i ≤ input.size) :
    ∀ i ∈ xs.foldl (fun ys unit => next input ys (· == unit)) ps, i ≤ input.size := by
  induction xs generalizing ps with
  | nil => exact h
  | cons u xs ih => exact ih _ (next_bound _ _ _)

theorem consume_bound (u : Bool) (input : Array Nat) (ps : List Nat) (tok : Token)
    (h : ∀ i ∈ ps, i ≤ input.size) :
    ∀ i ∈ consume u input ps tok, i ≤ input.size := by
  cases tok with
  | literal c => exact units_bound _ _ _ h
  | star => exact fun i mem => ((wildcard_mem _ _ _).mp mem).2
  | one => exact next_bound _ _ _
  | group b => exact next_bound _ _ _

theorem advance_bound (u : Bool) (input : Array Nat) (xs suffix : List Nat) (e : Expr)
    (h : ∀ i ∈ xs, i ≤ input.size) (hs : ∀ i ∈ suffix, i ≤ input.size) :
    ∀ i ∈ advance u input xs suffix e, i ≤ input.size := by
  induction e generalizing xs suffix with
  | empty => exact h
  | atom tok => exact consume_bound u input xs tok h
  | seq a b ihA ihB =>
    simp only [advance]
    apply ihA _ _ (ihB _ _ h hs)
    split
    · exact ihB _ _ h hs
    · exact ihB _ _ hs hs
  | alt a b ihA ihB =>
    intro i mem
    rcases (branch_iff _ _ _ _ _ _ _).mp mem with left | right
    · exact ihA _ _ h hs i left
    · exact ihB _ _ h hs i right
  | many required body ih =>
    simp only [advance,repeatPositions]
    apply visit_bound _ _ (fun ys hy => ih ys suffix hy hs)
    all_goals split
    all_goals first | exact h | exact ih _ _ h hs
  | exclude body =>
    exact fun i mem => ((exclude_iff _ _ _ _ _ _).mp mem).1.2

end Vnpm.ExtGlob
