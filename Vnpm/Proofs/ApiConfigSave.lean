import Vnpm.Api.ConfigSave

namespace Vnpm.Api.ConfigSave

variable (initial current : Kind) (same empty : Bool)

theorem skip_iff :
    decideSave initial current same empty = .ok .skip ↔
      initial = .missing ∧ current = .missing ∧ empty = true := by
  cases initial <;> cases current <;> cases same <;> cases empty <;> simp [decideSave]

theorem create_iff :
    decideSave initial current same empty = .ok .create ↔
      initial = .missing ∧ current = .missing ∧ empty = false := by
  cases initial <;> cases current <;> cases same <;> cases empty <;> simp [decideSave]

theorem write_iff :
    decideSave initial current same empty = .ok .write ↔
      initial = .regular ∧ current = .regular ∧ same = true ∧ empty = false := by
  cases initial <;> cases current <;> cases same <;> cases empty <;> simp [decideSave]

theorem delete_iff :
    decideSave initial current same empty = .ok .delete ↔
      initial = .regular ∧ current = .regular ∧ same = true ∧ empty = true := by
  cases initial <;> cases current <;> cases same <;> cases empty <;> simp [decideSave]

theorem invalid_iff :
    decideSave initial current same empty = .error .invalidFile ↔
      initial = .refused ∨ current = .refused := by
  cases initial <;> cases current <;> cases same <;> cases empty <;> simp [decideSave]

theorem stale_iff :
    decideSave initial current same empty = .error .stale ↔
      initial ≠ .refused ∧ current ≠ .refused ∧
      (initial ≠ current ∨ (initial = .regular ∧ same = false)) := by
  cases initial <;> cases current <;> cases same <;> cases empty <;> simp [decideSave]

theorem invalid_source :
    plan (.arr [.bool false,.null,.bool same,.bool empty]) = .error (failure .invalidFile) := by
  rfl

theorem reject_stale :
    plan (.arr [.bool true,.bool true,.bool false,.bool empty]) = .error (failure .stale) := by
  rfl

theorem accepted_write (a : Json) (i : Kind) (initialOK : parse a = .ok i)
    (b : Json) (j : Kind) (currentOK : parse b = .ok j) :
    plan (.arr [a,b,.bool same,.bool empty]) = .ok (.str "write") ↔
      i = .regular ∧ j = .regular ∧ same = true ∧ empty = false := by
  simp only [plan, initialOK, currentOK]
  cases i <;> cases j <;> cases same <;> cases empty <;>
    simp [Bind.bind, Except.bind, Except.mapError, Pure.pure, Except.pure, decideSave, encode]

end Vnpm.Api.ConfigSave
