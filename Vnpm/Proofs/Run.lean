import Vnpm.Lifecycle.Run

namespace Vnpm.Lifecycle.Run

theorem primary_event {s : Scripts} {name : String} {args : List String} {step : Step} {windows : Bool}
    (h : primary s name args windows = some step) : step.event = name ∧ step.args = args := by
  simp only [primary] at h
  split at h
  · cases h; exact ⟨rfl,rfl⟩
  split at h
  · cases h; exact ⟨rfl,rfl⟩
  cases eq : s.lookup name <;> simp [eq] at h
  subst step
  exact ⟨rfl,rfl⟩

theorem explicit_env {s : Scripts} {cmd : String} (args : List String) (windows : Bool)
    (declared : s.lookup "env" = some cmd) (present : cmd.isEmpty = false) :
    primary s "env" args windows = some ⟨"env",cmd,args,false⟩ := by
  simp [primary,declared,present]

theorem default_env {s : Scripts} (args : List String) (windows : Bool)
    (absent : (s.lookup "env").getD "" = "") :
    primary s "env" args windows = some ⟨"env",if windows then "SET" else "env",args,false⟩ := by
  simp [primary,absent]

theorem ignored {s : Scripts} {name : String} {args : List String} {step : Step} {windows : Bool}
    (h : primary s name args windows = some step) (ifPresent : Bool) :
    plan s name args true ifPresent windows = some [step] := by
  simp [plan,h,around]

theorem absent {s : Scripts} {name : String} {args : List String} {windows : Bool}
    (h : primary s name args windows = none) (ignore : Bool) :
    plan s name args ignore false windows = none ∧ plan s name args ignore true windows = some [] := by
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
theorem argument_scope {s : Scripts} {name : String} {args : List String} {ignore ifPresent windows : Bool}
    {steps : List Step} {x : Step} (h : plan s name args ignore ifPresent windows = some steps)
    (member : x ∈ steps) (other : x.event ≠ name) :
    x.args = [] ∧ x.restart = false ∧ (x.event = "pre" ++ name ∨ x.event = "post" ++ name) ∧
    s.lookup x.event = some x.script ∧ x.script ≠ "" := by
  unfold plan at h
  cases eq : primary s name args windows with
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
