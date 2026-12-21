import Vnpm.Runtime.Write

namespace Vnpm.Runtime.WriteGuard

open System

theorem select_iff (expected : Option String) (prior : Option FilePath) (current : Snapshot)
    (dest : FilePath) :
    select expected prior current = some dest ↔ current.content = expected ∧
      (∀ old, prior = some old → old = current.target) ∧ current.target = dest := by
  cases prior <;> simp [select, and_assoc]

theorem stale {expected : Option String} {current : Snapshot}
    (changed : current.content ≠ expected) (prior : Option FilePath) :
    select expected prior current = none := by
  simp [select, changed]

theorem retargeted {old : FilePath} {current : Snapshot} (moved : old ≠ current.target)
    (expected : Option String) : select expected (some old) current = none := by
  simp [select, moved]

theorem ready {expected : Option String} {old dest : FilePath} {current : Snapshot}
    (accepted : select expected (some old) current = some dest) :
    old = dest ∧ current.target = dest ∧ current.content = expected := by
  obtain ⟨data, same, out⟩ := (select_iff _ _ _ _).mp accepted
  exact ⟨(same _ rfl).trans out, out, data⟩

end Vnpm.Runtime.WriteGuard
