import Vnpm.Api.ConfigAuthError

namespace Vnpm.Api.ConfigAuthError

open Config.Auth

/-- JS retains the problem objects by identity and passes their projected
    strings in access order. The two public error paths must agree. -/
def fields (p : Problem) : Json :=
  let entry := ConfigAuth.encode p
  if entry.text "action" == "delete" then
    .arr [.str (entry.text "key"),.str (entry.text "where")]
  else
    .arr [.str (entry.text "from"),.str (entry.text "to"),.str (entry.text "where")]

theorem describe_encoded (p : Problem) :
    line (fields p) = some p.describe := by
  rcases p with ⟨location,key,destination⟩
  cases destination <;> rfl

theorem preserve_list (problems : List Problem) :
    (problems.map fields).mapM line = some (problems.map Problem.describe) := by
  induction problems with
  | nil => rfl
  | cons p rest ih => simp [List.mapM_cons,describe_encoded,ih]

theorem agreement (problems : List Problem) :
    plan (.arr (problems.map fields)) = .ok (.str (invalidMessage problems)) := by
  simp only [plan,preserve_list]
  rfl

theorem nonempty_report (files : List Json) (groups : List (List Problem))
    (valid : files.mapM ConfigAuth.inspectFile = .ok groups) (found : groups.flatten ≠ []) :
    ∃ msg : String, ConfigAuth.check (.arr files) =
      .ok (.arr [.str msg,.arr (groups.flatten.map ConfigAuth.encode)]) ∧
      plan (.arr (groups.flatten.map fields)) = .ok (.str msg) := by
  refine ⟨_,?_,agreement groups.flatten⟩
  simp only [ConfigAuth.check,valid,Bind.bind,Except.bind]
  cases h : groups.flatten with
  | nil => contradiction
  | cons => rfl

theorem reject_bad_line (rows : List Json) (bad : Json) (invalidLine : line bad = none) :
    plan (.arr (bad :: rows)) = .error invalid := by
  simp [plan,List.mapM_cons,invalidLine]
  rfl

end Vnpm.Api.ConfigAuthError
