import Vnpm.Lifecycle.Browse

namespace Vnpm.Lifecycle.Browse

theorem target_part (t : Target) (s : String) (member : s ∈ t.parts) :
    s ≠ "" ∧ s ≠ "." ∧ s ≠ ".." ∧ s.contains '/' = false ∧ s.contains '\x00' = false := by
  have h := List.all_eq_true.mp t.safe s member
  simp [part] at h ⊢
  grind

theorem rooted (t : Target) (modules : String) :
    (t.path modules).startsWith (modules ++ "/") ∧ ".." ∉ t.parts ∧ t.parts ≠ [] := by
  refine ⟨?_, fun h => (target_part t _ h).2.2.1 rfl, t.descendant⟩
  simp [Target.path]

theorem clamped (name : String) (empty : Config.Path.components name = []) :
    target name = none := by simp [target,empty]

theorem edit_safe {input : String} {t : Target} (ok : edit input = some t) :
    input.startsWith "/" = false ∧ ".." ∉ input.splitOn "/" := by
  simp [edit,guard,Option.bind_eq_some_iff] at ok
  simpa using ok.1

theorem interactive {shell name : String} {args : List String} {plan : Shell}
    (ok : explore shell (name :: args) = some plan) : plan.interactive ↔ args = [] := by
  simp [explore,Option.bind_eq_some_iff] at ok
  obtain ⟨_,_,rfl⟩ := ok
  simp

theorem explicit_command {shell name : String} {args : List String} {plan : Shell}
    (ok : explore shell (name :: args) = some plan)
    (nonempty : SemVer.trim (String.intercalate " " args) ≠ "") :
    plan.command = SemVer.trim (String.intercalate " " args) := by
  simp [explore,Option.bind_eq_some_iff] at ok
  obtain ⟨_,_,rfl⟩ := ok
  simp [nonempty]

theorem editor_failure {code : Nat} (nonzero : code ≠ 0) :
    rebuild (.exited code) = false := by
  cases code <;> simp_all [rebuild]

theorem no_rebuild_after_spawn_error (errno : Nat) :
    rebuild (.failed errno) = false := rfl

end Vnpm.Lifecycle.Browse
