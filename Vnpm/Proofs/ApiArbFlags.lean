import Vnpm.Api.ArbFlags
import Vnpm.Proofs.Flags

namespace Vnpm.Api.ArbFlags
open Graph

theorem role_index (r : Role) :
    roles[r.peer.toNat + 2 * r.optional.toNat + 4 * r.dev.toNat]? = some r := by
  obtain ⟨p,o,d⟩ := r
  cases p <;> cases o <;> cases d <;> decide

theorem unique_names (x y : Bit) (h : x.name = y.name) : x = y := by
  cases x <;> cases y <;> simp [Bit.name] at h ⊢

theorem scan_once (b : Bit) : edgeOrder.count b = 1 ∧ linkOrder.count b = 1 := by
  cases b <;> decide

/-- For a real edge the source test and edge table are exactly the
    conditions that retain the corresponding bit in the solver. -/
theorem preservation (s : Flags) (k : Kind) (b : Bit) :
    ((sources b).any (Bit.get s) || preserves (role k) b) = b.get (s.through k) := by
  cases b <;> simp [Bit.get, sources, preserves, role, overlap, Flags.through]
  cases k <;> simp [Kind.isOptional, Bool.or_left_comm, Bool.or_comm]

theorem applied (s d : Flags) (k : Kind) (b : Bit) :
    resulting s d (role k) b = b.get (d.meet (s.through k)) := by
  have meet_bit : ∀ f : Flags, b.get (d.meet f) = (b.get d && b.get f) := by
    intro f
    cases b <;> rfl
  rw [meet_bit, ← preservation]
  unfold resulting clear
  cases b.get d <;> cases (sources b).any (Bit.get s) <;> cases preserves (role k) b <;> rfl

theorem dropped (s d : Flags) (r : Role) (b : Bit) (h : clear s d r b = true) :
    b.get d = true ∧ resulting s d r b = false := by
  constructor
  · simp [clear] at h
    exact h.1.1
  · simp [resulting,h]

theorem change_reduces (s d : Flags) (k : Kind) (b : Bit) (h : clear s d (role k) b = true) :
    (d.meet (s.through k)).rank < d.rank := by
  apply Flags.meet_decreases
  intro eq
  obtain ⟨yes,no⟩ := dropped _ _ _ _ h
  rw [applied, eq, yes] at no
  contradiction

theorem link_clear (s d : Flags) (b : Bit) :
    (b.get d && !b.get s) = true ↔ b.get d = true ∧ b.get (d.meet s) = false := by
  cases b <;> simp [Bit.get, Flags.meet] <;> grind

theorem trim_correct (f : Flags) :
    (f.devOptional && !overlap.any (Bit.get f)) = f.trim.devOptional := by
  simp [overlap, Bit.get, Flags.trim, Bool.and_assoc]

theorem scheduled (w : Flags.Work) (loc : String) (mask : Flags) (link : Bool) :
    (w.limit loc mask link).pending = loc :: w.pending ↔
      w.atLoc loc ≠ (w.atLoc loc).meet mask ∨ link = true ∧ loc ∉ w.seen := by
  unfold Flags.Work.limit
  dsimp only
  split
  · rename_i changed
    simpa using changed
  · rename_i no
    have ne : w.pending ≠ loc :: w.pending := by
      intro h
      have := congrArg List.length h
      simp at this
    simpa [ne] using no

end Vnpm.Api.ArbFlags
