import Vnpm.Config.IniArray

namespace Vnpm.Config.Ini

theorem gap_fill (g : Gap) (path other : List String) (i j : Nat) :
    ((g.fill path i).any (Gap.contains · other j)) =
    (g.contains other j && !(path == other && i == j)) := by
  apply Bool.eq_iff_iff.mpr
  unfold Gap.fill
  split <;> simp [Gap.contains] at *
  · grind
  · grind

theorem missing_fill (s : Sparse) (path other : List String) (i j : Nat) :
    (s.fill path i).missing other j =
    (s.missing other j && !(path == other && i == j)) := by
  simp only [Sparse.missing, Sparse.fill]
  induction s.gaps with
  | nil => simp
  | cons g rest ih =>
    simp only [List.flatMap_cons, List.any_append, List.any_cons, gap_fill g, ih]
    cases path == other <;> cases i == j <;> simp_all

theorem fill_defined (s : Sparse) (path : List String) (i : Nat) :
    (s.fill path i).missing path i = false := by
  simp [missing_fill]

theorem grow_bound (s : Sparse) (path : List String) (start stop : Nat)
    (bounded : s.expanded ≤ maxExpansion) :
    (s.grow path start stop).expanded ≤ maxExpansion := by
  unfold Sparse.grow
  split <;> (try split) <;> simp_all <;> omega

theorem grow_rejected (s : Sparse) (path : List String) (start stop : Nat)
    (large : maxExpansion < stop - start) :
    (s.grow path start stop).error.isSome := by
  unfold Sparse.grow
  split <;> (try split) <;> first | rfl | omega

theorem grown_missing (s : Sparse) (path : List String) (start stop i : Nat)
    (within : start ≤ i ∧ i < stop) (ok : (s.grow path start stop).error = none) :
    (s.grow path start stop).missing path i = true := by
  unfold Sparse.grow at *
  split at ok
  · omega
  · split at ok
    · contradiction
    · rename_i grow bound
      simp only [ite_eq_right grow, ite_eq_right bound, Sparse.missing, List.any_cons]
      exact Bool.or_eq_true_iff.mpr (.inl (by simp [Gap.contains, within.1, within.2]))

theorem resize_length (s : Sparse) (path : List String) (xs : List Json) (n : Nat)
    (ok : (resize s path xs n).2.error = none) :
    (resize s path xs n).1.length = n := by
  simp only [resize] at *
  split <;> (try split) <;> simp_all <;> omega

theorem resize_prefix (s : Sparse) (path : List String) (xs : List Json) (n j : Nat)
    (old : j < xs.length) (kept : j < n) :
    (resize s path xs n).1[j]? = xs[j]? := by
  simp only [resize]
  split <;> (try split) <;> simp [List.getElem?_append_left old, kept]

theorem set_length (s : Sparse) (path : List String) (xs : List Json) (i : Nat) (value : Json)
    (ok : (setIndex s path xs i value).2.error = none) :
    (setIndex s path xs i value).1.length = max xs.length (i+1) := by
  simp only [setIndex] at *
  split <;> (try split) <;> simp_all
  · omega
  · rw [resize_length _ _ _ _ ok]
    omega

theorem set_value (s : Sparse) (path : List String) (xs : List Json) (i : Nat) (value : Json)
    (ok : (setIndex s path xs i value).2.error = none) :
    (setIndex s path xs i value).1[i]? = some value := by
  simp only [setIndex] at *
  split <;> (try split) <;> simp_all
  · have len := resize_length _ _ _ _ ok
    rw [List.getElem?_append_right (Nat.le_of_eq len)]
    simp [len]

theorem set_other (s : Sparse) (path : List String) (xs : List Json) (i j : Nat) (value : Json)
    (old : j < xs.length) (ne : i ≠ j) :
    (setIndex s path xs i value).1[j]? = xs[j]? := by
  simp only [setIndex]
  split
  · exact List.getElem?_set_ne ne
  · rename_i h
    split
    · rfl
    · rename_i valid
      have ok : (resize s path xs i).2.error = none := by simpa using valid
      have len := resize_length _ _ _ _ ok
      rw [List.getElem?_append_left (by omega)]
      exact resize_prefix _ _ _ _ _ old (by omega)

theorem named_property (s : Sparse) (path : List String) (xs : List Json) (key : String)
    (value : Json) (other : key ≠ "length") (named : Json.index? key = none) :
    setProperty s path xs key value = (xs,s) := by
  simp [setProperty, other, named]

theorem length_range (v : Json) (n : Nat) :
    arrayLength? v = some n ↔ lengthNumber? v = some n ∧ n < 2^32 := by
  cases h : lengthNumber? v with
  | none => simp [arrayLength?,h]
  | some m =>
    by_cases bound : m < 2^32 <;> simp [arrayLength?,h,guard,bound]
    · intro eq
      exact eq ▸ bound
    · change (none : Option Nat) = some n ↔ _
      simp
      omega

theorem length_invalid (s : Sparse) (path : List String) (xs : List Json) (v : Json)
    (convert : badStringInput v = false) (invalid : arrayLength? v = none) :
    setProperty s path xs "length" v = (xs,{s with error := some "Invalid array length"}) := by
  simp [setProperty,convert,invalid]

theorem length_overflow (s : Sparse) (path : List String) (xs : List Json) (v : Json)
    (n : Nat) (convert : badStringInput v = false)
    (found : lengthNumber? v = some n) (large : 2^32 ≤ n) :
    setProperty s path xs "length" v = (xs,{s with error := some "Invalid array length"}) := by
  apply length_invalid _ _ _ _ convert
  simp [arrayLength?,found,guard, Nat.not_lt.mpr large]

theorem length_conversion (s : Sparse) (path : List String) (xs : List Json) (v : Json)
    (origin : Bool) (bad : origin = true ∨ badStringInput v = true) :
    setProperty s path xs "length" v origin =
      (xs,{s with error := some "Cannot convert object to primitive value"}) := by
  rcases bad with h | h <;> simp [setProperty,h]

theorem property_length (s : Sparse) (path : List String) (xs : List Json) (v : Json)
    (n : Nat) (found : arrayLength? v = some n)
    (ok : (setProperty s path xs "length" v).2.error = none) :
    (setProperty s path xs "length" v).1.length = n := by
  cases h : badStringInput v <;> simp [setProperty,h,found] at ok ⊢
  exact resize_length _ _ _ _ ok

theorem bad_array (xs : List Json) :
    badStringInput (.arr xs) = true ↔ ∃ item ∈ xs, badStringInput item = true := by
  simp [badStringInput,List.any_eq_true]

theorem null_set (s : Sparse) (path : List String) (key : String) (v : Json)
    (ready : s.error = none) :
    (insertAt s path .null v [key]).2.error =
      some ("Cannot set properties of null (setting '" ++ key ++ "')") := by
  simp [insertAt,ready,nullParentError]
  rfl

theorem null_read (s : Sparse) (path : List String) (key next : String) (rest : List String)
    (v : Json) (ready : s.error = none) :
    (insertAt s path .null v (key :: next :: rest)).2.error =
      some "Cannot convert undefined or null to object" := by
  simp [insertAt,ready,nullParentError]

theorem array_child_error (s : Sparse) (path : List String) (xs : List Json)
    (key : String) (rest : List String) (v : Json) (err : String) (origin : Bool)
    (ready : s.error = none)
    (failed : (insertAt s (key :: path) ((getProperty? s path xs key).getD (.obj [])) v rest origin).2.error =
      some err) :
    (insertAt s path (.arr xs) v (key :: rest) origin).1 = .arr xs ∧
    (insertAt s path (.arr xs) v (key :: rest) origin).2.error = some err := by
  simp [insertAt,ready,failed]

theorem object_child_error (s : Sparse) (path : List String) (xs : Json.Fields)
    (key : String) (rest : List String) (v : Json) (err : String) (origin : Bool)
    (ready : s.error = none)
    (failed : (insertAt s (key :: path) (((Json.obj xs).get? key).getD (.obj [])) v rest origin).2.error =
      some err) :
    (insertAt s path (.obj xs) v (key :: rest) origin).1 = .obj xs ∧
    (insertAt s path (.obj xs) v (key :: rest) origin).2.error = some err := by
  simp [insertAt,ready,failed]

theorem explicit_null_item (s : Sparse) (path : List String) (xs : List Json)
    (key leaf : String) (i : Nat) (rest : List String) (v : Json) (ready : s.error = none)
    (index : Json.index? key = some i) (present : s.missing path i = false)
    (atIndex : xs[i]? = some .null) (origin : Bool := false) :
    (insertAt s path (.arr xs) v (key :: leaf :: rest) origin).1 = .arr xs ∧
    (insertAt s path (.arr xs) v (key :: leaf :: rest) origin).2.error = some (nullParentError leaf rest) := by
  apply array_child_error _ _ _ _ _ _ _ origin ready
  simp [getProperty?,index,present,atIndex,guard,insertAt,ready]

end Vnpm.Config.Ini
