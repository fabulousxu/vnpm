import Vnpm.Api.ExecLock

namespace Vnpm.Exec.Lease

theorem older_iff (now stamp : Int) :
    expired now stamp = true ↔ 60000000000 < now * 1000000 - stamp := by
  simp [expired]
  omega

theorem exact_boundary (now : Int) :
    expired now (now * 1000000 - 60000000000) = false ∧
    expired now (now * 1000000 - 60000000001) = true := by
  simp [expired]
  omega

theorem retry_bounds (delay : Nat) (lo : first ≤ delay) :
    first ≤ next delay ∧ next delay ≤ 5000 := by
  unfold first at *
  unfold next
  omega

theorem nondecreasing (delay : Nat) (hi : delay ≤ 5000) :
    delay ≤ next delay ∧ (next delay = delay → delay = 0 ∨ delay = 5000) := by
  unfold next
  omega

theorem owner_identity {active : Bool} {a b : Observation} (h : renew active a b) :
    active ∧ a.inode ≠ "" ∧ a.device = b.device ∧ a.inode = b.inode := by
  simp [renew,owned] at h
  grind

theorem same_precision {active : Bool} {a b : Observation} (h : renew active a b) :
    a.precise = b.precise := by
  simp [renew,owned] at h
  grind

theorem precise_iff (active : Bool) (a b : Observation) (h : a.precise) :
    renew active a b = true ↔ active ∧ a.inode ≠ "" ∧ a.device = b.device ∧
      a.inode = b.inode ∧ b.precise ∧ a.stamp = b.stamp := by
  simp [renew,owned,h,and_assoc]

theorem coarse_iff (active : Bool) (a b : Observation) (h : a.precise = false) :
    renew active a b = true ↔ active ∧ a.inode ≠ "" ∧ a.device = b.device ∧
      a.inode = b.inode ∧ b.precise = false ∧ rounded a.stamp = rounded b.stamp := by
  simp [renew,owned,h,and_assoc]

theorem released_unusable (a b : Observation) : renew false a b = false := by
  simp [renew]

theorem fresh_accepted (a : Observation) (h : a.inode ≠ "") :
    renew true a a = true := by
  simp [renew,owned,h]

end Vnpm.Exec.Lease
