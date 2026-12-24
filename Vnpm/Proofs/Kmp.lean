import Vnpm.Data.Kmp

namespace Vnpm.Kmp

/-- An overlap of exactly k units, and the maximal such overlap. -/
structure Fits (word text : List Nat) (k : Nat) : Prop where
  bound : k ≤ word.length
  suffix : word.take k <:+ text

structure Best (word text : List Nat) (k : Nat) : Prop extends Fits word text k where
  max : ∀ n, Fits word text n → n ≤ k

theorem Fits.length {word text : List Nat} {k : Nat} (h : Fits word text k) :
    k ≤ text.length := by
  simpa only [List.length_take_of_le h.bound] using h.suffix.length_le

theorem zero (word text : List Nat) : Fits word text 0 :=
  ⟨Nat.zero_le _, by simp⟩

theorem start (word : List Nat) : Best word [] 0 :=
  ⟨zero _ _, fun _ h => h.length⟩

theorem fits_succ {word text : List Nat} {k x : Nat} :
    Fits word (text ++ [x]) (k+1) ↔ Fits word text k ∧ word[k]? = some x := by
  constructor
  · intro h
    have bound : k < word.length := h.bound
    obtain ⟨pre, eq⟩ := h.suffix
    rw [List.take_succ_eq_append_getElem bound, ← List.append_assoc] at eq
    have len := congrArg List.length eq
    simp only [List.length_append, List.length_singleton] at len
    obtain ⟨pre_eq, last⟩ := List.append_inj eq (by simp only [List.length_append]; omega)
    exact ⟨⟨Nat.le_of_lt bound, pre, pre_eq⟩,
      List.getElem?_eq_some_iff.mpr ⟨bound, by simpa using last⟩⟩
  · rintro ⟨h, unit⟩
    obtain ⟨bound, _⟩ := List.getElem?_eq_some_iff.mp unit
    obtain ⟨pre, eq⟩ := h.suffix
    refine ⟨bound, pre, ?_⟩
    rw [List.take_add_one, unit, ← List.append_assoc, eq]
    rfl

theorem fits_shorter {word text : List Nat} {k n : Nat}
    (prev : Fits word text k) (shorter : Fits word text n) (lt : n < k) :
    Fits word (word.take k).tail n := by
  refine ⟨shorter.bound, List.suffix_iff_eq_drop.mpr ?_⟩
  rw [List.length_tail, List.length_take_of_le prev.bound,
    List.length_take_of_le shorter.bound, List.drop_tail]
  have hs := List.suffix_iff_eq_drop.mp prev.suffix
  have ht := List.suffix_iff_eq_drop.mp shorter.suffix
  rw [List.length_take_of_le prev.bound] at hs
  rw [List.length_take_of_le shorter.bound] at ht
  rw [hs, List.drop_drop, ht]
  have := prev.length
  congr 1
  omega

/-- Every prefix already stored has the correct longest proper border.
    Removing the first unit of that prefix excludes its full length. -/
def Valid (word : List Nat) (table : Array Nat) : Prop :=
  ∀ k, 0 < k → k ≤ table.size → Best word (word.take k).tail (fallback table k)

theorem advance_from {word text : List Nat} {table : Array Nat} {k x : Nat}
    (valid : Valid word table) (room : k ≤ table.size)
    (prior : Fits word text k)
    (limit : ∀ n, Fits word (text ++ [x]) n → n ≤ k+1) :
    Best word (text ++ [x]) (advance word.toArray table k x) := by
  rw [advance, List.getElem?_toArray]
  split
  · rename_i same
    exact ⟨fits_succ.mpr ⟨prior, same⟩, limit⟩
  · rename_i miss
    have shorter (n : Nat) (fits : Fits word (text ++ [x]) (n+1)) : n < k := by
      have bound := limit (n+1) fits
      have ne : n ≠ k := by
        rintro rfl
        exact miss (fits_succ.mp fits).2
      omega
    by_cases empty : k = 0
    · subst k
      rw [ite_eq_right (by omega)]
      refine ⟨zero _ _, ?_⟩
      rintro (_|n) fits
      · exact Nat.zero_le _
      · exact (Nat.not_lt_zero n (shorter n fits)).elim
    · have border := valid k (by omega) room
      have lt : fallback table k < k := by
        have small := border.toFits.length
        rw [List.length_tail, List.length_take_of_le prior.bound] at small
        omega
      rw [ite_eq_left lt]
      refine advance_from valid (Nat.le_trans (Nat.le_of_lt lt) room)
        ⟨border.bound, border.suffix.trans ((List.tail_suffix _).trans prior.suffix)⟩ ?_
      rintro (_|n) fits
      · exact Nat.zero_le _
      · exact Nat.succ_le_succ (border.max n
          (fits_shorter prior (fits_succ.mp fits).1 (shorter n fits)))
termination_by k

theorem advance_best {word text : List Nat} {table : Array Nat} {k : Nat}
    (x : Nat) (valid : Valid word table) (room : k ≤ table.size)
    (prior : Best word text k) :
    Best word (text ++ [x]) (advance word.toArray table k x) := by
  apply advance_from valid room prior.toFits
  rintro (_|n) fits
  · exact Nat.zero_le _
  · exact Nat.succ_le_succ (prior.max n (fits_succ.mp fits).1)

theorem valid_push {word : List Nat} {table : Array Nat} {k : Nat}
    (old : Valid word table) (last : Best word (word.take (table.size+1)).tail k) :
    Valid word (table.push k) := by
  intro n pos bound
  rw [Array.size_push] at bound
  rw [fallback, Array.getElem?_push]
  by_cases final : n = table.size + 1
  · subst n
    simpa using last
  · rw [ite_eq_right (by omega)]
    exact old n pos (by omega)

theorem valid_extend {word : List Nat} {table : Array Nat} {x : Nat}
    (old : Valid word table) (pos : 0 < table.size) (unit : word[table.size]? = some x) :
    Valid word (extend word.toArray table x) := by
  have prior := old table.size pos (Nat.le_refl _)
  obtain ⟨lt, _⟩ := List.getElem?_eq_some_iff.mp unit
  have len := List.length_take_of_le (Nat.le_of_lt lt)
  have nonempty : word.take table.size ≠ [] := by
    intro h
    rw [h, List.length_nil] at len
    omega
  have bound := prior.toFits.length
  rw [List.length_tail, len] at bound
  apply valid_push old
  rw [List.take_add_one, unit, List.tail_append_of_ne_nil nonempty]
  exact advance_best x old (by omega) prior

theorem valid_fold {word : List Nat} {table : Array Nat} (rest : List Nat)
    (old : Valid word table) (pos : 0 < table.size) (bound : table.size ≤ word.length)
    (pending : word.drop table.size = rest) :
    let result := rest.foldl (extend word.toArray) table
    Valid word result ∧ result.size = word.length := by
  induction rest generalizing table with
  | nil =>
    have len := congrArg List.length pending
    rw [List.length_drop, List.length_nil] at len
    exact ⟨old, show table.size = word.length by omega⟩
  | cons x xs ih =>
    have unit : word[table.size]? = some x := by
      rw [← List.head?_drop, pending]
      rfl
    have next : (extend word.toArray table x).size = table.size + 1 := by
      simp [extend]
    obtain ⟨lt,_⟩ := List.getElem?_eq_some_iff.mp unit
    apply ih (valid_extend old pos unit)
    · omega
    · omega
    · rw [next, ← List.tail_drop, pending]
      rfl

theorem valid_build (head : Nat) (rest : List Nat) :
    let word := head :: rest
    let table := build word.toArray rest
    Valid word table ∧ table.size = word.length := by
  have init : Valid (head :: rest) #[0] := by
    intro k pos bound
    have eq : k = 1 := by simp at bound; omega
    subst k
    exact start _
  exact valid_fold rest init (by decide) (by simp) rfl

theorem scan {word text : List Nat} {k : Nat} {table : Array Nat} (rest : List Nat)
    (valid : Valid word table) (full : table.size = word.length)
    (prior : Best word text k) :
    Best word (text ++ rest) (rest.foldl (advance word.toArray table) k) := by
  induction rest generalizing text k with
  | nil => simpa
  | cons x xs ih =>
    have room : k ≤ table.size := full.symm ▸ prior.bound
    simpa using ih (advance_best x valid room prior)

theorem longest_spec (word text : List Nat) :
    longest word text <+: word ∧ longest word text <:+ text ∧
    ∀ part : List Nat, part <+: word → part <:+ text →
      part.length ≤ (longest word text).length := by
  cases word with
  | nil => simp [longest]
  | cons a xs =>
    obtain ⟨valid, full⟩ := valid_build a xs
    have best := scan text valid full (start _)
    rw [List.nil_append] at best
    refine ⟨List.take_prefix _ _, best.suffix, ?_⟩
    intro part hp hs
    rw [longest, List.length_take_of_le best.bound]
    apply best.max
    exact ⟨hp.length_le, (List.prefix_iff_eq_take.mp hp) ▸ hs⟩

theorem unique {word text part : List Nat} (hp : part <+: word) (hs : part <:+ text)
    (big : ∀ alt : List Nat, alt <+: word → alt <:+ text → alt.length ≤ part.length) :
    longest word text = part := by
  obtain ⟨hp', hs', bound⟩ := longest_spec word text
  have eq := Nat.le_antisymm (big _ hp' hs') (bound _ hp hs)
  rw [List.suffix_iff_eq_drop.mp hs', eq, ← List.suffix_iff_eq_drop.mp hs]

/-- Number of lookups pat[k]? in an actual transition. A full match
    followed by another unit also counts its initial out-of-bounds lookup. -/
inductive Checks (pat table : Array Nat) (x : Nat) : Nat → Nat → Prop
  | hit {k : Nat} (same : pat[k]? = some x) : Checks pat table x k 1
  | stop {k : Nat} (miss : pat[k]? ≠ some x) (last : ¬fallback table k < k) :
      Checks pat table x k 1
  | back {k n : Nat} (miss : pat[k]? ≠ some x) (lt : fallback table k < k)
      (tail : Checks pat table x (fallback table k) n) : Checks pat table x k (n+1)

theorem checks_exist (pat table : Array Nat) (x k : Nat) :
    ∃ n, Checks pat table x k n := by
  by_cases same : pat[k]? = some x
  · exact ⟨1, .hit same⟩
  · by_cases lt : fallback table k < k
    · obtain ⟨n, tail⟩ := checks_exist pat table x (fallback table k)
      exact ⟨n+1, .back same lt tail⟩
    · exact ⟨1, .stop same lt⟩
termination_by k

theorem Checks.unique {pat table : Array Nat} {x k n m : Nat}
    (h : Checks pat table x k n) (h' : Checks pat table x k m) : n = m := by
  induction h generalizing m with
  | hit => cases h' <;> first | rfl | contradiction
  | stop => cases h' <;> first | rfl | contradiction
  | back _ _ _ ih =>
    cases h' with
    | back _ _ tail => exact congrArg Nat.succ (ih tail)
    | _ => contradiction

theorem Checks.bound {pat table : Array Nat} {x k n : Nat} (h : Checks pat table x k n) :
    n + advance pat table k x ≤ k + 2 := by
  induction h with
  | hit same => rw [advance, ite_eq_left same]; omega
  | stop miss last => rw [advance, ite_eq_right miss, ite_eq_right last]; omega
  | back miss lt _ ih => rw [advance, ite_eq_right miss, ite_eq_left lt]; omega

/-- The two folds use the same transition. During construction the
    current state is the final link. During scanning it is the accumulator. -/
inductive Pass {α : Type} (pat : Array Nat) (links : α → Array Nat) (state : α → Nat)
    (step : α → Nat → α) : α → List Nat → Nat → Prop
  | nil (s : α) : Pass pat links state step s [] 0
  | cons {s : α} {x : Nat} {xs : List Nat} {n m : Nat}
      (one : Checks pat (links s) x (state s) n)
      (rest : Pass pat links state step (step s x) xs m) :
      Pass pat links state step s (x :: xs) (n + m)

theorem pass_exists {α : Type} (pat : Array Nat) (links : α → Array Nat) (state : α → Nat)
    (step : α → Nat → α) (s : α) (xs : List Nat) :
    ∃ n, Pass pat links state step s xs n := by
  induction xs generalizing s with
  | nil => exact ⟨0, .nil s⟩
  | cons x xs ih =>
    obtain ⟨n, one⟩ := checks_exist pat (links s) x (state s)
    obtain ⟨m, tail⟩ := ih (step s x)
    exact ⟨n+m, .cons one tail⟩

theorem Pass.unique {α : Type} {pat : Array Nat} {links : α → Array Nat} {state : α → Nat}
    {step : α → Nat → α} {s : α} {xs : List Nat} {n m : Nat}
    (h : Pass pat links state step s xs n) (h' : Pass pat links state step s xs m) :
    n = m := by
  induction h generalizing m with
  | nil => cases h'; rfl
  | cons one _ ih =>
    cases h' with
    | cons first tail => rw [one.unique first, ih tail]

theorem Pass.bound {α : Type} {pat : Array Nat} {links : α → Array Nat} {state : α → Nat}
    {step : α → Nat → α} {s : α} {xs : List Nat} {n : Nat}
    (trace : Pass pat links state step s xs n)
    (transition : ∀ t x, state (step t x) = advance pat (links t) (state t) x) :
    n + state (xs.foldl step s) ≤ state s + 2 * xs.length := by
  induction trace with
  | nil => simp
  | @cons s x xs n m one _ ih =>
    rw [List.foldl_cons, List.length_cons]
    rw [transition] at ih
    have := one.bound
    omega

/-- Only the head of the pattern is pre-initialized. The counters
    describe the exact folds used in build and longest, in execution order. -/
def Work (head : Nat) (rest text : List Nat) (pre search : Nat) : Prop :=
  let pat := (head :: rest).toArray
  let table := build pat rest
  Pass pat id (fun t => fallback t t.size) (extend pat) #[0] rest pre ∧
  Pass pat (fun _ => table) id (advance pat table) 0 text search

theorem work_exists (head : Nat) (rest text : List Nat) :
    ∃ pre search, Work head rest text pre search := by
  let pat := (head :: rest).toArray
  let table := build pat rest
  obtain ⟨p, buildTrace⟩ := pass_exists pat id (fun t => fallback t t.size) (extend pat) #[0] rest
  obtain ⟨n, scanTrace⟩ := pass_exists pat (fun _ => table) id (advance pat table) 0 text
  exact ⟨p, n, buildTrace, scanTrace⟩

theorem work_unique {head p n p' n' : Nat} {rest text : List Nat}
    (a : Work head rest text p n) (b : Work head rest text p' n') : p = p' ∧ n = n' :=
  ⟨a.1.unique b.1, a.2.unique b.2⟩

theorem last_link (pat table : Array Nat) (x : Nat) :
    fallback (extend pat table x) (extend pat table x).size =
      advance pat table (fallback table table.size) x := by
  simp only [extend, fallback, Array.size_push, Nat.add_sub_cancel, Array.getElem?_push,
    ↓reduceIte, Option.getD_some]

theorem work_bound {head pre search : Nat} {rest text : List Nat}
    (run : Work head rest text pre search) :
    pre + search + (longest (head :: rest) text).length ≤ 2 * (rest.length + text.length) := by
  have init := run.1.bound (last_link _)
  have read := run.2.bound (fun _ _ => rfl)
  have first : fallback #[0] #[0].size = 0 := by decide
  dsimp only [id] at init read
  rw [first] at init
  simp only [longest, List.length_take]
  omega

end Vnpm.Kmp
