import Vnpm.Archive.GitUcs4
import Vnpm.Proofs.GitEncoding

namespace Vnpm.Archive.GitUcs4

open GitModules

theorem lead_invalid (b : UInt8) : lead b = none ↔
    128 ≤ b.toNat ∧ b.toNat < 194 ∨ 254 ≤ b.toNat := by
  unfold lead
  dsimp
  repeat' first | split | solve | simp <;> omega

theorem lead_length (b : UInt8) (q : Pending) (h : lead b = some (.more q)) :
    1 ≤ q.left ∧ q.left ≤ 5 ∧ 128 ≤ q.minimum ∧ q.value < 32 := by
  unfold lead at h
  dsimp at h
  repeat' split at h
  all_goals simp at h
  all_goals subst q; simp <;> omega

theorem continuation (p : Pending) (b : UInt8) (h : 1 < p.left)
    (lo : 128 ≤ b.toNat) (hi : b.toNat < 192) :
    read p b = some (.more ⟨p.left - 1,p.minimum,p.value * 64 + (b.toNat - 128)⟩) := by
  simp [read,show p.left ≠ 0 by omega,Nat.not_lt.mpr lo,Nat.not_le.mpr hi,h]

theorem complete (p : Pending) (b : UInt8) (last : p.left = 1) (n : Nat) :
    read p b = some (.done n) ↔
      128 ≤ b.toNat ∧ b.toNat < 192 ∧ n = p.value * 64 + (b.toNat - 128) ∧
      p.minimum ≤ n ∧ n < 0x80000000 ∧ (n < 0xd800 ∨ 0xe000 ≤ n) := by
  simp [read,last]
  omega

theorem valid_value (p : Pending) (b : UInt8) (n : Nat) (h : read p b = some (.done n)) :
    n < 0x80000000 ∧ (n < 0xd800 ∨ 0xe000 ≤ n) := by
  by_cases last : p.left = 1
  · exact ((complete p b last n).mp h).2.2.2.2
  by_cases empty : p.left = 0
  · simp only [read,empty,beq_self_eq_true,↓reduceIte,lead] at h
    repeat' split at h
    all_goals simp at h
    omega
  · simp [read,empty,show 1 < p.left by omega] at h

theorem truncated {α : Type} (p : Pending) (out : α) (h : 0 < p.left) :
    finish (some (p,out)) = none := by
  simp [finish,guard,Nat.ne_of_gt h]

def lengths (state : Option (Pending × ByteArray)) : Option (Pending × Nat) :=
  state.map (Prod.map id ByteArray.size)

theorem step_size (big : Bool) (state : Option (Pending × ByteArray)) (b : UInt8) :
    lengths (step (GitEncoding.unit32 big) state b) = step count (lengths state) b := by
  cases state with
  | none => rfl
  | some state =>
    obtain ⟨p,out⟩ := state
    cases h : read p b with
    | none => simp [lengths,step,h]
    | some s => cases s <;> simp [lengths,step,h,count,GitEncoding.unit32_size]

theorem fold_size (big : Bool) (state : Option (Pending × ByteArray)) (xs : List UInt8) :
    lengths (xs.foldl (step (GitEncoding.unit32 big)) state) =
      xs.foldl (step count) (lengths state) := by
  induction xs generalizing state with
  | nil => rfl
  | cons b xs ih => rw [List.foldl_cons,List.foldl_cons,ih,step_size]

theorem finish_size (state : Option (Pending × ByteArray)) :
    (finish state).map ByteArray.size = finish (lengths state) := by
  cases state with
  | none => rfl
  | some s =>
    obtain ⟨p,out⟩ := s
    by_cases h : p.left = 0 <;> simp [finish,lengths,guard,h] <;> rfl

theorem measured (big : Bool) (raw : ByteArray) :
    (write big raw).map ByteArray.size = size raw := by
  simp only [write,size,scan,finish_size,← Array.foldl_toList,fold_size]
  rfl

theorem fallback (big : Bool) (raw : ByteArray) (left : Balance)
    (bad : size raw = none) : convert big raw left = some (raw,left) := by
  simp [convert,bad]

theorem convert_accounted (big : Bool) (raw out : ByteArray) (left next : Balance)
    (ok : convert big raw left = some (out,next)) :
    left.bytes = next.bytes + (out.size - raw.size) ∧ left.modules = next.modules := by
  cases hw : write big raw with
  | none =>
    simp [convert,← measured big,hw] at ok
    simp [← ok.1,← ok.2]
  | some buf =>
    simp [convert,← measured big,hw,Option.bind_eq_some_iff] at ok
    obtain ⟨budget,rfl⟩ := ok
    simpa using accounted budget

end Vnpm.Archive.GitUcs4
