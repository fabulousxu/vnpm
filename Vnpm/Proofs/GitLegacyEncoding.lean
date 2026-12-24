import Vnpm.Archive.GitLegacyEncoding
import Vnpm.Proofs.GitEncoding

namespace Vnpm.Archive.GitLegacyEncoding

open GitModules

theorem ascii (p : Page) (c : Char) (h : c.toNat < 128) :
    byte p c = some c.toNat.toUInt8 := by
  simp [byte,h]

theorem latin1_value (c : Char) (b : UInt8) :
    byte .latin1 c = some b ↔ c.toNat = b.toNat := by
  have hb := b.toNat_lt
  simp only [byte]
  split
  · rw [Option.some.injEq,← UInt8.toNat_inj,Nat.toUInt8,UInt8.toNat_ofNat']
    omega
  · split
    · rw [Option.some.injEq,← UInt8.toNat_inj,Nat.toUInt8,UInt8.toNat_ofNat']
      omega
    · simp; omega

theorem c1_rejected (c : Char) (lo : 128 ≤ c.toNat) (hi : c.toNat < 160) :
    byte .windows c = none := by
  simp [byte,Nat.not_lt.mpr lo,hi,show c.toNat < 256 by omega]

theorem replaced_rejected (c : Char) (lo : 128 ≤ c.toNat) (hi : c.toNat < 256)
    (occupied : latin9.any (·.2 == c.toNat.toUInt8)) :
    byte .latin9 c = none := by
  simp [byte,Nat.not_lt.mpr lo,hi,occupied]

theorem failure_sticks (p : Page) (xs : List Char) :
    xs.foldl (push p) none = none := by
  induction xs with
  | nil => rfl
  | cons _ _ ih => exact ih

theorem fold_failure (p : Page) (xs : List Char) (out : ByteArray) :
    xs.foldl (push p) (some out) = none ↔ ∃ c ∈ xs, byte p c = none := by
  induction xs generalizing out with
  | nil => simp
  | cons c xs ih =>
    cases h : byte p c with
    | none => simp [push,h,failure_sticks]
    | some b =>
      have pushed : push p (some out) c = some (out.push b) := by simp [push,h]
      rw [List.foldl_cons,pushed,ih]
      simp [h]

theorem fold_size (p : Page) (xs : List Char) (out result : ByteArray)
    (ok : xs.foldl (push p) (some out) = some result) : result.size = out.size + xs.length := by
  induction xs generalizing out with
  | nil => simp at ok; simp [ok]
  | cons c xs ih =>
    cases h : byte p c with
    | none =>
      have pushed : push p (some out) c = none := by simp [push,h]
      rw [List.foldl_cons,pushed,failure_sticks] at ok
      contradiction
    | some b =>
      have pushed : push p (some out) c = some (out.push b) := by simp [push,h]
      rw [List.foldl_cons,pushed] at ok
      rw [ih _ ok,ByteArray.size_push,List.length_cons]
      omega

theorem utf8_size (xs : List Char) : xs.length ≤ xs.utf8Encode.size := by
  induction xs with
  | nil => simp
  | cons c xs ih =>
    have pos : [c].utf8Encode.size ≠ 0 := by simp
    rw [List.utf8Encode_cons,ByteArray.size_append,List.length_cons]
    omega

theorem fallback (p : Page) (raw : ByteArray) (s : String)
    (valid : String.fromUTF8? raw = some s) (bad : ∃ c ∈ s.toList, byte p c = none) :
    single p raw = raw := by
  simp [single,valid,String.foldl_eq_foldl_toList,(fold_failure p _ _).mpr bad]

theorem single_size (p : Page) (raw : ByteArray) : (single p raw).size ≤ raw.size := by
  cases h : String.fromUTF8? raw with
  | none => simp [single,h]
  | some s =>
    cases r : s.toList.foldl (push p) (some ByteArray.empty) with
    | none => simp [single,h,String.foldl_eq_foldl_toList,r]
    | some out =>
      have hs := fold_size p _ _ _ r
      have u := utf8_size s.toList
      rw [String.utf8Encode_toList] at u
      have eq : s.toByteArray = raw := by
        unfold String.fromUTF8? at h
        split at h
        · cases h; rfl
        · contradiction
      rw [eq] at u
      simpa [single,h,String.foldl_eq_foldl_toList,r,hs] using u

theorem convert_accounted (name : String) (raw out : ByteArray) (left next : Balance)
    (ok : convert name raw left = some (out,next)) :
    left.bytes = next.bytes + (out.size - raw.size) ∧ left.modules = next.modules := by
  unfold convert at ok
  split at ok
  · simp at ok; simp [← ok.1,← ok.2]
  · split at ok
    · rename_i p _
      simp at ok
      simp [← ok.1,← ok.2,Nat.sub_eq_zero_of_le (single_size p raw)]
    · exact GitEncoding.convert_accounted _ _ _ _ _ ok

end Vnpm.Archive.GitLegacyEncoding
