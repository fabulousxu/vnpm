import Vnpm.Runtime.InstallAudit

namespace Vnpm.Runtime.InstallAudit.Slot

variable {α : Type}

theorem claimed (s : Slot α) (op : IO α) :
    s.claim.1 = some op ↔ s = .pending op := by
  cases s <;> simp [claim]

theorem exclusive (s : Slot α) (op : IO α) (take : s.claim.1 = some op) :
    s.claim.2 = .joining := by
  rw [(claimed ..).mp take]
  rfl

theorem cannot_replay (s : Slot α) : s.claim.2.claim.1 = none := by
  cases s <;> rfl

theorem visible (s : Slot α) (x : α) : s.result = some x ↔ s = .finished x := by
  cases s <;> simp [result]

theorem complete_iff (answer : Except IO.Error α) (x : α) :
    (complete answer).result = some x ↔ answer = .ok x := by
  cases answer <;> simp [complete, result]

theorem error_iff (answer : Except IO.Error α) (e : IO.Error) :
    complete answer = .failed e ↔ answer = .error e := by
  cases answer <;> simp [complete]

theorem done_stable (answer : Except IO.Error α) :
    (complete answer).claim = (none, complete answer) := by
  cases answer <;> rfl

end Vnpm.Runtime.InstallAudit.Slot
