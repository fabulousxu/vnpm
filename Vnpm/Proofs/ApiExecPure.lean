import Vnpm.Api.ExecPure

namespace Vnpm.Api.ExecPure

def names : List String := ["exec.bin","exec.request","exec.initial","exec.add","exec.lookup",
  "exec.find","exec.scan","exec.test","exec.required","exec.plan","exec.prompt","exec.options"]

theorem accepted (method : String) :
    (select method).isSome = true ↔ method ∈ names := by
  unfold select
  split <;> simp_all [names] <;> grind

theorem rejects (method : String) (data : Json) (outside : method ∉ names) :
    dispatch method data = .error unknown := by
  unfold dispatch
  split
  · rename_i f h
    exact (outside ((accepted _).mp (by simp [h]))).elim
  · rfl

theorem origin (method : String) (data result : Json)
    (h : dispatch method data = .ok result) :
    method ∈ names ∧ ∃ run, select method = some run ∧ run data = .ok result := by
  unfold dispatch at h
  split at h
  · rename_i f found
    exact ⟨(accepted method).mp (by simp [found]),f,found,h⟩
  · contradiction

theorem request_success (data result : Json) (h : dispatch "exec.request" data = .ok result) :
    ∃ spec, ExecMatch.parse data = .ok spec ∧ ExecMatch.describe spec = result := by
  change (ExecMatch.parse data).map ExecMatch.describe = .ok result at h
  cases hx : ExecMatch.parse data with
  | error e => simp [hx, Except.map] at h
  | ok spec =>
    simp [hx, Except.map] at h
    exact ⟨spec,rfl,h⟩

theorem option_equivalence (data : Json) :
    dispatch "exec.options" data = TreeOptions.prepare data := by rfl

theorem missing_heap (data : Json) (h : (data.text "heap").toNat? = none) :
    dispatch "exec.options" data = .error invalid := by
  rw [option_equivalence]
  simp [TreeOptions.prepare,h]
  rfl

theorem rejection_precedes_validation (data : Json) (limit : Nat)
    (heap : (data.text "heap").toNat? = some limit) (err : Error)
    (invalidAddress : TreeOptions.registry (data.get "registry") = .error err) :
    dispatch "exec.options" data = .error err := by
  rw [option_equivalence]
  simp [TreeOptions.prepare,heap,invalidAddress,bind,Except.bind]

end Vnpm.Api.ExecPure
