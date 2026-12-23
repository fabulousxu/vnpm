import Vnpm.Api.ConfigPure

namespace Vnpm.Api.ConfigPure

theorem distinct_names : (handlers.map Prod.fst).Nodup := by decide

theorem configuration_names : (handlers.map Prod.fst).all (fun key => key.toList.take 7 == "config.".toList) = true ∧
    "config.discover" ∉ handlers.map Prod.fst ∧ "config.save" ∉ handlers.map Prod.fst := by
  decide

theorem accepted (method : String) :
    (handlers.lookup method).isSome = true ↔ method ∈ handlers.map Prod.fst := by
  constructor
  · intro h
    cases entry : handlers.lookup method with
    | none => simp [entry] at h
    | some run =>
      obtain ⟨before,after,table,_⟩ := List.lookup_eq_some_iff.mp entry
      rw [table]
      simp
  · rintro member
    cases entry : handlers.lookup method with
    | some run => rfl
    | none =>
      rw [List.lookup_eq_none_iff] at entry
      obtain ⟨p,h,pair⟩ := List.mem_map.mp member
      exact (bne_iff_ne.mp (entry p h) pair.symm).elim

theorem reject_unknown (method : String) (data : Json) (outside : method ∉ handlers.map Prod.fst) :
    dispatch method data = .error unknown := by
  have h := mt (accepted method).mp outside
  cases found : handlers.lookup method with
  | none => simp [dispatch,found]
  | some run => simp [found] at h

theorem success (method : String) (data result : Json)
    (ok : dispatch method data = .ok result) :
    ∃ run, (method,run) ∈ handlers ∧ handlers.lookup method = some run ∧ run data = .ok result := by
  unfold dispatch at ok
  split at ok
  · rename_i run found
    obtain ⟨before,after,table,_⟩ := List.lookup_eq_some_iff.mp found
    exact ⟨run,by rw [table]; simp,found,ok⟩
  · contradiction

theorem discovery_refused (data : Json) :
    dispatch "config.discover" data = .error unknown :=
  reject_unknown _ _ configuration_names.2.1

theorem write_refused (data : Json) :
    dispatch "config.save" data = .error unknown :=
  reject_unknown _ _ configuration_names.2.2

end Vnpm.Api.ConfigPure
