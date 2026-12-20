import Vnpm.Cache.Verify

namespace Vnpm.Cache

theorem keep_iff (marked : Bool) (expected measured : String) :
    classify marked expected measured = .keep ↔ marked = true ∧ expected = measured := by
  cases marked <;> simp [classify]

theorem corrupt_iff (marked : Bool) (expected measured : String) :
    classify marked expected measured = .corrupt ↔ marked = true ∧ expected ≠ measured := by
  cases marked <;> simp [classify]

theorem account_bytes (s : Stats) (d : Disposition) (size : Nat) :
    (s.add d size).kept + (s.add d size).removed = s.kept + s.removed + size := by
  cases d <;> simp [Stats.add] <;> omega

theorem account_content (s : Stats) (d : Disposition) (size : Nat) :
    (s.add d size).verified + (s.add d size).reclaimed = s.verified + s.reclaimed + 1 := by
  cases d <;> simp [Stats.add] <;> omega

theorem account_index (s : Stats) (present : Bool) :
    (s.record present).entries + (s.record present).missing = s.entries + s.missing + 1 := by
  cases present <;> simp [Stats.record] <;> omega

end Vnpm.Cache
