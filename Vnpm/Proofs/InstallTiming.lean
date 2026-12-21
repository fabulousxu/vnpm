import Vnpm.Runtime.SaveInstall

namespace Vnpm.Runtime.Transaction

open Install.Transaction

theorem restores_only_moves (staging : String) (a : Action) :
    restoring staging a = true ↔
      ∃ src dst, a = .move src dst ∧ src.startsWith (staging ++ "/") = true := by
  cases a <;> simp [restoring]

theorem classifies_inverse (staging src dst : String) :
    restoring staging (Action.move src dst).inverse = true ↔
      dst.startsWith (staging ++ "/") = true := by
  rfl

theorem Elapsed.total (t : Elapsed) (staging : String) (a : Action) (ns : Nat) :
    let u := t.add staging a ns
    u.cleanup + u.restore = t.cleanup + t.restore + ns := by
  unfold add
  split <;> simp only <;> omega

theorem Elapsed.monotone (t : Elapsed) (staging : String) (a : Action) (ns : Nat) :
    let u := t.add staging a ns
    t.cleanup ≤ u.cleanup ∧ t.restore ≤ u.restore := by
  unfold add
  split <;> simp

theorem Elapsed.exclusive (t : Elapsed) (staging : String) (a : Action) (ns : Nat) :
    let u := t.add staging a ns
    u.cleanup = t.cleanup ∨ u.restore = t.restore := by
  unfold add
  split <;> simp

end Vnpm.Runtime.Transaction

namespace Vnpm.Runtime.Reify

open Install

theorem saving_iff (p : Save.Policy) :
    saving p = true ↔ p.dry = false ∧ p.globalMode = false ∧ p.command ≠ "ci" ∧
      (p.save = true ∨ p.updated = true) := by
  simp [saving, Save.Policy.project, and_assoc]

theorem saving_lock (p : Save.Policy) : p.lock = (saving p && p.useLock) := by
  simp [Save.Policy.lock, saving, Bool.and_left_comm, Bool.and_comm]

theorem saving_manifests (p : Save.Policy) (h : p.manifests = true) : saving p = true := by
  obtain ⟨project, save⟩ := Bool.and_eq_true_iff.mp h
  simp [saving, project, save]

end Vnpm.Runtime.Reify
