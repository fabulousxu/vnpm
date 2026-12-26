import Vnpm.CLI.ExitHandler

namespace Vnpm.CLI.ExitHandler

/-- This is the guard immediately preceding the timestamp write in
    `finish`. Even a present notice cannot consume a failed stderr flush. -/
theorem consume_iff (message : Option String) (written drained : Bool) :
    consume message written drained = true ↔
      (∃ text, message = some text) ∧ written = true ∧ drained = true := by
  cases message <;> simp [consume]

theorem outcome_explicit (code : UInt32) (inherited : Option UInt32) :
    outcome (some (some code)) inherited = code := rfl

theorem outcome_unhandled (inherited : Option UInt32) :
    outcome (some none) inherited = inherited.getD 1 := by
  cases inherited <;> rfl

theorem outcome_success (inherited : Option UInt32) :
    outcome none inherited = inherited.getD 0 := by
  cases inherited <;> rfl

/-- A numeric errno wins even when the error also carries a different
    numeric code. npm changes a zero errno to 1 before the OS converts it. -/
theorem status_errno (error : Json) (n : Int) (h : numeric (error.get "errno") = some n) :
    status error = if n = 0 then 1 else n := by
  simp [status,h]

theorem status_code (error : Json) (n : Int) (h : numeric (error.get "errno") = none)
    (k : numeric (error.get "code") = some n) :
    status error = if n = 0 then 1 else n := by
  simp [status,h,k]

theorem status_nonzero (error : Json) : status error ≠ 0 := by
  simp only [status, beq_iff_eq]
  split <;> simp_all

end Vnpm.CLI.ExitHandler

namespace Vnpm.CLI.NodeSupport

/-- The startup diagnostic accepts only parsed, already trimmed versions
    outside the npm engines range. -/
theorem warning_iff (version : String) :
    (warning version).isSome = true ↔
      version = version.trimAscii.toString ∧ (SemVer.parse version).isSome = true ∧
        supported version = false := by
  have neg : (!supported version) = true ↔ supported version = false := by
    cases supported version <;> decide
  simp only [warning, guard, Bool.and_eq_true, beq_iff_eq, neg, and_assoc]
  split
  · exact iff_of_true rfl (by assumption)
  · exact iff_of_false Bool.false_ne_true (by assumption)

end Vnpm.CLI.NodeSupport
