import Vnpm.Package.GitPlan

namespace Vnpm.Package.GitPlan

theorem disabled_empty (opts : Options) (state : State) (locked : Bool)
    (off : opts.enabled = false) :
    (check opts state).map (steps · locked) = .ok [] := by
  simp [check, off, Except.map, disabled, steps]

theorem dirty_rejected (opts : Options) (on : opts.enabled) (noForce : opts.force = false) :
    check opts .dirty = .error "Git working directory not clean." := by
  simp [check, on, noForce]

theorem steps_authorized {opts : Options} {state : State} {p : Permission} {locked : Bool}
    (h : check opts state = .ok p) (active : steps p locked ≠ []) :
    opts.enabled ∧ (state = .clean ∨ (state = .dirty ∧ opts.force)) := by
  by_cases on : opts.enabled
  · refine ⟨on, ?_⟩
    cases state with
    | clean => exact .inl rfl
    | dirty =>
      by_cases force : opts.force
      · exact .inr ⟨rfl, force⟩
      · simp [check, on, force] at h
    | missing | outside =>
      simp [check, on] at h
      subst p
      simp [steps, disabled] at active
  · simp [check, on] at h
    subst p
    simp [steps, disabled] at active

theorem addLock_iff (p : Permission) (updated : Bool) :
    Step.addLock ∈ steps p updated ↔ p.publishTag ∧ updated := by
  cases h : p.publishTag <;> cases updated <;> simp [steps, h]

theorem tag_after_commit (p : Permission) (updated : Bool)
    (tag : Step.tag ∈ steps p updated) :
    ∃ before, steps p updated = before ++ [.commit, .tag] := by
  cases h : p.publishTag with
  | false => simp [steps, h] at tag
  | true =>
    refine ⟨[.addManifest] ++ (if updated then [.addLock] else []), ?_⟩
    simp [steps, h]

end Vnpm.Package.GitPlan
