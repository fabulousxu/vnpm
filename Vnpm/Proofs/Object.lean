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

end Vnpm.Json
