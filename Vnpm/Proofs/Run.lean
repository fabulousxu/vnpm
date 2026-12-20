import Vnpm.Lifecycle.Run

namespace Vnpm.Lifecycle.Run

theorem primary_event {s : Scripts} {name : String} {args : List String} {step : Step}
    (h : primary s name args = some step) : step.event = name ∧ step.args = args := by
  simp only [primary] at h
  split at h
  · cases h; exact ⟨rfl,rfl⟩
  split at h
  · cases h; exact ⟨rfl,rfl⟩
  cases eq : s.lookup name <;> simp [eq] at h
  subst step
  exact ⟨rfl,rfl⟩

theorem ignored {s : Scripts} {name : String} {args : List String} {step : Step}
    (h : primary s name args = some step) (ifPresent : Bool) :
    plan s name args true ifPresent = some [step] := by
  simp [plan,h,around]

theorem absent {s : Scripts} {name : String} {args : List String}
    (h : primary s name args = none) (ignore : Bool) :
    plan s name args ignore false = none ∧ plan s name args ignore true = some [] := by
  simp [plan,h]

theorem hook_entry {s : Scripts} {event : String} {x : Step} (h : x ∈ hook s event) :
    x.args = [] ∧ x.event = event ∧ x.restart = false ∧
    s.lookup event = some x.script ∧ x.script ≠ "" := by
  unfold hook at h
  cases eq : s.lookup event with
  | none => simp [eq] at h
  | some cmd =>
    simp only [eq,Option.getD_some] at h
    split at h
    · contradiction
    · simp at h
      subst x
      simp_all

/-- Automatically scheduled pre/post scripts cannot receive
    arguments intended for the requested script. -/
theorem argument_scope {s : Scripts} {name : String} {args : List String} {ignore ifPresent : Bool}
    {steps : List Step} {x : Step} (h : plan s name args ignore ifPresent = some steps)
    (member : x ∈ steps) (other : x.event ≠ name) :
    x.args = [] ∧ x.restart = false ∧ (x.event = "pre" ++ name ∨ x.event = "post" ++ name) ∧
    s.lookup x.event = some x.script ∧ x.script ≠ "" := by
  unfold plan at h
  cases eq : primary s name args with
  | none => cases ifPresent <;> simp_all
  | some main =>
    simp only [eq,Option.some.injEq] at h
    subst steps
    have event := (primary_event eq).1
    cases ignore <;> simp [around,event] at member
    · rcases member with pre | rfl | post
      · obtain ⟨a,b,c,d,e⟩ := hook_entry pre
        exact ⟨a,c,.inl b,by rw [b]; exact d,e⟩
      · exact (other event).elim
      · obtain ⟨a,b,c,d,e⟩ := hook_entry post
        exact ⟨a,c,.inr b,by rw [b]; exact d,e⟩
    · subst x
      exact (other event).elim

end Vnpm.Lifecycle.Run
