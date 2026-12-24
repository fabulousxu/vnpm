import Vnpm.Archive.GitLegacyEncoding
import Vnpm.Proofs.GitEncoding
import Vnpm.Proofs.GitCodePage
import Vnpm.Proofs.GitUcs4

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

theorem tag_interval (c : Char) :
    keep c = false ↔ 0xe0000 ≤ c.toNat ∧ c.toNat < 0xe0080 := by
  simp [keep]

theorem emit_filtered (p : Page) (xs : List Char) (out : Option ByteArray) :
    xs.foldl (emit p) out = (xs.filter keep).foldl (push p) out := by
  induction xs generalizing out with
  | nil => rfl
  | cons c xs ih =>
    cases h : keep c <;> simp [emit,h,ih]

theorem single_failure (p : Page) (xs : List Char) (out : ByteArray) :
    xs.foldl (emit p) (some out) = none ↔
      ∃ c ∈ xs, keep c = true ∧ byte p c = none := by
  simp only [emit_filtered,fold_failure,List.mem_filter]
  grind

theorem fallback (p : Page) (raw : ByteArray) (s : String)
    (valid : String.fromUTF8? raw = some s)
    (bad : ∃ c ∈ s.toList, keep c = true ∧ byte p c = none) :
    single p raw = raw := by
  simp [single,valid,String.foldl_eq_foldl_toList,(single_failure p _ _).mpr bad]

theorem single_size (p : Page) (raw : ByteArray) : (single p raw).size ≤ raw.size := by
  cases h : String.fromUTF8? raw with
  | none => simp [single,h]
  | some s =>
    cases r : (s.toList.filter keep).foldl (push p) (some ByteArray.empty) with
    | none => simp [single,h,String.foldl_eq_foldl_toList,emit_filtered,r]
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
      simpa [single,h,String.foldl_eq_foldl_toList,emit_filtered,r,hs] using
        Nat.le_trans (List.length_filter_le keep s.toList) u

theorem visible_fold (xs : List Char) (s : String) :
    (xs.foldl addVisible s).toList = s.toList ++ xs.filter keep := by
  induction xs generalizing s with
  | nil => simp
  | cons c xs ih =>
    cases h : keep c <;> simp [addVisible,h,ih]

theorem visible_exact (s : String) : (visible s).toList = s.toList.filter keep := by
  simp [visible,String.foldl_eq_foldl_toList,visible_fold]

theorem supplementary_iff (s : String) :
    supplementary (visible s) = true ↔
      ∃ c ∈ s.toList, keep c = true ∧ 65536 ≤ c.toNat := by
  have aux (xs : List Char) (flag : Bool) :
      xs.foldl (fun yes c => yes || c.toNat ≥ 65536) flag = true ↔
        flag = true ∨ ∃ c ∈ xs, 65536 ≤ c.toNat := by
    induction xs generalizing flag with
    | nil => simp
    | cons c xs ih => simp [ih,or_assoc]
  simp only [supplementary,String.foldl_eq_foldl_toList,visible_exact,aux,List.mem_filter]
  grind

theorem narrow_fallback (f : GitEncoding.Wide) (raw : ByteArray) (left : Balance) (s : String)
    (valid : String.fromUTF8? raw = some s)
    (bad : ∃ c ∈ s.toList, keep c = true ∧ 65536 ≤ c.toNat) :
    narrow f raw left = some (raw,left) := by
  simp [narrow,valid,(supplementary_iff s).mpr bad]

theorem narrow_accounted (f : GitEncoding.Wide) (raw out : ByteArray) (left next : Balance)
    (ok : narrow f raw left = some (out,next)) :
    left.bytes = next.bytes + (out.size - raw.size) ∧ left.modules = next.modules := by
  unfold narrow at ok
  split at ok
  · simp at ok; simp [← ok.1,← ok.2]
  · cases h : String.fromUTF8? raw with
    | none => simp [h] at ok; simp [← ok.1,← ok.2]
    | some s =>
      cases r : supplementary (visible s) with
      | true => simp [h,r] at ok; simp [← ok.1,← ok.2]
      | false =>
        simp [h,r,Option.bind_eq_some_iff] at ok
        obtain ⟨budget,rfl⟩ := ok
        simpa [GitEncoding.encode_size] using accounted budget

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
    · split at ok
      · exact GitCodePage.convert_accounted _ _ _ _ _ ok
      · split at ok
        · exact narrow_accounted _ _ _ _ _ ok
        · split at ok
          · exact GitUcs4.convert_accounted _ _ _ _ _ ok
          · exact GitEncoding.convert_accounted _ _ _ _ _ ok

end Vnpm.Archive.GitLegacyEncoding
