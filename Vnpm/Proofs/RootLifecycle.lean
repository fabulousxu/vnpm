import Vnpm.Lifecycle.Install

namespace Vnpm.Lifecycle.Install

theorem ignored (cmd : String) (globalMode : Bool) (added : List String) (time : Moment) :
    events cmd true globalMode added time = [] := by simp [events]

theorem nonempty_add (ignore globalMode : Bool) (pkg : String) (added : List String) (time : Moment) :
    events "install" ignore globalMode (pkg :: added) time = [] := by simp [events]

theorem preinstall (cmd : String) (globalMode ignore : Bool) (added : List String) (time : Moment) :
    "preinstall" ∈ events cmd ignore globalMode added time ↔
      ignore = false ∧ globalMode = false ∧
      ((cmd = "ci" ∧ time = .afterCleanup) ∨ (cmd = "install" ∧ added = [] ∧ time = .beforeResolve)) := by
  by_cases ci : cmd = "ci"
  · subst cmd
    cases time <;> simp [events,after] <;> grind
  by_cases install : cmd = "install"
  · subst cmd
    cases time <;> simp [events,after] <;> grind
  simp [events,ci,install]

theorem explicit {pkg : Json} {event : String}
    (h : Package.Update.truthy ((pkg.get "scripts").get event)) (gyp : Bool) :
    script pkg event gyp = some ((pkg.get "scripts").get event) := by simp [script,h]

theorem default_install {pkg : Json} {event : String}
    (h : Package.Update.truthy ((pkg.get "scripts").get event) = false) (gyp : Bool) :
    script pkg event gyp = some (.str "node-gyp rebuild") ↔
      event = "install" ∧ gyp = true ∧
      Package.Update.truthy ((pkg.get "scripts").get "preinstall") = false ∧
      Package.Update.truthy ((pkg.get "scripts").get "install") = false ∧ pkg.get "gypfile" ≠ .bool false := by
  simp [script,h,Review.considerGyp,and_assoc]
  intro _ _ _ _
  cases pkg.get "gypfile" with
  | bool b => cases b <;> simp
  | _ => simp

theorem post_events (cmd : String) (globalMode ignore : Bool) (added : List String) :
    events cmd ignore globalMode added .afterInstall = after ↔
      ignore = false ∧ globalMode = false ∧ (cmd = "ci" ∨ cmd = "install" ∧ added = []) := by
  simp [events,after]
  grind

theorem no_test_on_error {code : UInt32} (h : code ≠ 0) : proceed code = false := by simp [proceed,h]

end Vnpm.Lifecycle.Install
