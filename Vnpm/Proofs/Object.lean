import Vnpm.Data.Object
import Vnpm.Proofs.Json

namespace Vnpm.Json

theorem get_set (d : Json) (k : String) (v : Json) : (d.set k v).get? k = some v :=
  lookup_put k v d.fields

theorem get_set_other {k y : String} (h : y ≠ k) (d v : Json) :
    (d.set k v).get? y = d.get? y := lookup_put_other h v d.fields

theorem get_erase (d : Json) (k : String) : (d.erase k).get? k = none := by
  apply List.lookup_eq_none_iff.mpr
  intro p hp
  exact bne_iff_ne.mpr (Ne.symm (bne_iff_ne.mp (List.mem_filter.mp hp).2))

theorem get_setIfMissing (d : Json) (k : String) (v : Json) :
    (d.setIfMissing k v).get? k = (d.get? k).or (some v) := by
  cases h : d.get? k <;> simp [setIfMissing, h, get_set, Option.or]

theorem put_existing {xs : Fields} {key : String} {value : Json}
    (h : xs.lookup key = some value) : put key value xs = xs := by
  induction xs with
  | nil => simp at h
  | cons pair rest ih =>
    rcases pair with ⟨k, v⟩
    by_cases found : key = k
    · subst k
      simp at h
      simp [put, h]
    · have absent := beq_eq_false_iff_ne.mpr found
      simp [List.lookup_cons, absent] at h
      simp [put, absent, ih h]

theorem set_existing {d : Json} {key : String} {value : Json} (shape : Json.obj d.fields = d)
    (found : d.get? key = some value) : d.set key value = d := by
  unfold get? at found
  rw [set, put_existing found, shape]

theorem get_erase_other {key other : String} (h : other ≠ key) (d : Json) :
    (d.erase key).get? other = d.get? other := by
  change (d.fields.filter (·.1 != key)).lookup other = d.fields.lookup other
  induction d.fields with
  | nil => rfl
  | cons pair rest ih =>
    rcases pair with ⟨k, v⟩
    by_cases hk : k = key
    · subst k
      simp [List.lookup_cons, beq_eq_false_iff_ne.mpr h, ih]
    · simp [List.lookup_cons, hk, ih]

end Vnpm.Json
