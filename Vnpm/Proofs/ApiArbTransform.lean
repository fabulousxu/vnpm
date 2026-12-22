import Vnpm.Api.ArbTransform
import Vnpm.Proofs.Transform

namespace Vnpm.Api.ArbTransform
open Package Extensions

theorem first_forbidden (pkg out : Json) (names : List String) (key : String)
    (h : names.find? (fun n => !fields.contains n) = some key) :
    validate pkg names out = .error (problem pkg (Transform.fieldError pkg key) key) := by
  simp only [validate,h]
  rfl

theorem validated {pkg out : Json} {names result : List String}
    (ok : validate pkg names out = .ok result) :
    (∀ n ∈ names, n ∈ fields) ∧ Transform.validate pkg out = .ok () ∧ result = describe out := by
  cases h : names.find? (fun n => !fields.contains n) with
  | some key => rw [first_forbidden _ _ _ _ h] at ok; contradiction
  | none =>
    refine ⟨by simpa using List.find?_eq_none.mp h, ?_⟩
    simp only [validate,h] at ok
    split at ok
    · simp [throw,throwThe,MonadExceptOf.throw,Bind.bind,Except.bind] at ok
    · cases hv : Transform.validate pkg out with
      | error e => simp [hv,throw,throwThe,MonadExceptOf.throw] at ok
      | ok u =>
        cases u
        simp [hv,pure,Except.pure] at ok
        exact ⟨rfl,ok.symm⟩

theorem replacement_iff {pkg out : Json} {names result : List String}
    (ok : validate pkg names out = .ok result) (field : String) :
    field ∈ result ↔ field ∈ fields ∧ (out.get? field).isSome := by
  simp [(validated ok).2.2,describe]

theorem entry_type {pkg out value : Json} {names result : List String}
    (ok : validate pkg names out = .ok result) {field : String} (member : field ∈ result)
    (found : out.get? field = some value) :
    object value = true ∧ ∀ p ∈ value.fields, Transform.validEntry field p.2 = true :=
  Transform.entries_valid (validated ok).2.1 ((replacement_iff ok _).mp member).1 found

theorem ordered {pkg out : Json} {names result : List String}
    (ok : validate pkg names out = .ok result) : result.Sublist fields := by
  rw [(validated ok).2.2]
  exact List.filter_sublist

theorem promise (pkg : Json) : ∃ e, failure pkg .promise = .error e ∧
    e.code = "ENPMEXTENSIONRETURN" ∧ e.details = [("pkgid",.str (Transform.id pkg))] := by
  exact ⟨_,rfl,rfl,rfl⟩

theorem thrown (pkg : Json) (message : String) : ∃ e, failure pkg (.threw message) = .error e ∧
    e.code = "ENPMEXTENSIONTHROW" ∧ e.details = [("pkgid",.str (Transform.id pkg))] := by
  exact ⟨_,rfl,rfl,rfl⟩

theorem non_object (pkg value : Json) (bad : object value = false) :
    ∃ e, failure pkg (.value value) = .error e ∧ e.code = "ENPMEXTENSIONRETURN" := by
  simp [failure,Transform.returned,bad,problem]

end Vnpm.Api.ArbTransform
