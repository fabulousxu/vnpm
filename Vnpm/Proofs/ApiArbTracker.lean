import Vnpm.Api.ArbTracker

namespace Vnpm.Api.ArbTracker

theorem child_iff (p s c n : Bool) : choose true p s c n = .child ↔
    p = true ∧ s = true ∧ c = false := by
  cases p <;> cases s <;> cases c <;> cases n <;> decide

theorem repeated_child (adding : Bool) (n : Bool) :
    choose adding true true adding n = .skip := by cases adding <;> rfl

theorem root_close_iff (p s c n : Bool) :
    choose false p s c n = .finish ↔ p = true ∧ s = false := by
  cases p <;> cases s <;> cases c <;> cases n <;> decide

theorem advance_iff (p s c n : Bool) :
    choose false p s c n = .advance ↔ s = true ∧ (p = false ∨ c = true) := by
  cases p <;> cases s <;> cases c <;> cases n <;> decide

theorem duplicate (c n : Bool) :
    plan (.arr [.str "step",.bool true,.bool true,.bool false,.bool c,.bool n]) =
      .ok (.str "duplicate") := by rfl

theorem extend_open (c : Count) (valid : c.value ≤ c.total) :
    c.extend.done = false ∧ c.extend.total - c.extend.value = c.total - c.value + 1 := by
  rw [Count.done,decide_eq_false_iff_not]
  simp [Count.extend]
  omega

theorem finish_done (c : Count) :
    c.finish.done = true ∧ c.finish.value = c.total ∧ c.finish.total = c.total := by
  simp [Count.finish,Count.done]

theorem advance_done (c : Count) (openEntry : c.value < c.total) :
    c.advance.done = true ↔ c.value + 1 = c.total := by
  rw [Count.done,decide_eq_true_eq]
  simp [Count.advance]
  omega

theorem balanced (c : Count) : c.extend.advance.total - c.extend.advance.value = c.total - c.value := by
  simp [Count.extend,Count.advance]

theorem begin_extend (n : Nat) :
    let c := Nat.rec (motive := fun _ => Count) initial (fun _ c => c.extend.advance) n
    c.done = false ∧ c.total = 100 + n ∧ c.value = n := by
  induction n with
  | zero => decide
  | succ n ih =>
    simp [Count.advance, Count.extend, Count.done] at *
    omega

end Vnpm.Api.ArbTracker
