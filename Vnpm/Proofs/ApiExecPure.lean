import Vnpm.Api.ExecPure

namespace Vnpm.Api.ExecPure

def names : List String := ["exec.bin","exec.request","exec.initial","exec.add","exec.lookup",
  "exec.find","exec.required","exec.plan","exec.prompt"]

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

end Vnpm.Api.ExecPure
