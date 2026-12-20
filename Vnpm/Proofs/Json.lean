import Vnpm.Data.Json

namespace Vnpm.Json

theorem lookup_put (key : String) (value : Json) (xs : Fields) :
    (put key value xs).lookup key = some value := by
  induction xs with
  | nil => simp [put]
  | cons entry rest ih =>
    rcases entry with ⟨k, v⟩
    by_cases h : key = k
    · subst k; simp [put]
    · simp [List.lookup_cons, put, beq_eq_false_iff_ne.mpr h, ih]

theorem lookup_put_other {key other : String} (hne : other ≠ key) (value : Json) (xs : Fields) :
    (put key value xs).lookup other = xs.lookup other := by
  induction xs with
  | nil => simp [put, hne]
  | cons entry rest ih =>
    rcases entry with ⟨k, v⟩
    by_cases h : key = k
    · subst k; simp [List.lookup_cons, put, beq_eq_false_iff_ne.mpr hne]
    · simp [List.lookup_cons, put, h, ih]

end Vnpm.Json
