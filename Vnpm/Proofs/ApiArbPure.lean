import Vnpm.Api.ArbPure

namespace Vnpm.Api.ArbPure

set_option maxRecDepth 4096 in
theorem unique : (handlers.map Prod.fst).Nodup := by decide

theorem absent (method : String) (data : Json) (h : method ∉ handlers.map Prod.fst) :
    dispatch method data = .error unknown := by
  have empty : handlers.lookup method = none := by
    rw [List.lookup_eq_none_iff]
    intro pair hp
    exact bne_iff_ne.mpr fun he => h (List.mem_map.mpr ⟨pair,hp,he.symm⟩)
  simp [dispatch, empty]

theorem success (method : String) (data result : Json)
    (h : dispatch method data = .ok result) :
    ∃ run, (method,run) ∈ handlers ∧ run data = .ok result := by
  unfold dispatch at h
  split at h
  · rename_i run found
    obtain ⟨before,after,splitTable,_⟩ := List.lookup_eq_some_iff.mp found
    exact ⟨run, by rw [splitTable]; simp, h⟩
  · contradiction

theorem registered {method : String} {data result : Json}
    (h : dispatch method data = .ok result) :
    method ∈ handlers.map Prod.fst := by
  obtain ⟨run,mem,_⟩ := success _ _ _ h
  exact List.mem_map.mpr ⟨(method,run),mem,rfl⟩

end Vnpm.Api.ArbPure
