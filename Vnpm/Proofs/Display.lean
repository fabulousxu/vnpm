import Vnpm.Config.Display

namespace Vnpm.Config.Layers

/-- The complete multi-key read is rejected before any requested values are printed. -/
theorem getLines_public {cfg : Layers} {keys lines : List String}
    (h : cfg.getLines keys = .ok lines) (key : String) (mem : key ∈ keys) :
    cfg.privateField key = false := by
  unfold getLines at h
  split at h
  · contradiction
  · rename_i missing
    have rejected := List.find?_eq_none.mp missing key mem
    simp [readFailure] at rejected
    exact rejected.1.1

theorem publicJson_excludes {cfg : Layers} {key : String} {value : Json}
    (h : (key, value) ∈ cfg.publicJson.fields) :
    protectedKey key = false ∧ cfg.privateField key = false := by
  obtain ⟨k, hk, result⟩ := List.mem_filterMap.mp h
  have safe : cfg.privateField k = false := by
    simpa using (Bool.and_eq_true_iff.mp (List.mem_filter.mp hk).2).1
  have keyEq : k = key := by
    cases h' : cfg.find k <;> simp [h'] at result
    exact result.1
  subst key
  exact ⟨(Bool.or_eq_false_iff.mp safe).1, safe⟩

end Vnpm.Config.Layers
