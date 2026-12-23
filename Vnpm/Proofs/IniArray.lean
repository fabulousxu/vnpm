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

end Vnpm.Config.Ini
