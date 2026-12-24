import Vnpm.Archive.GitEncoding
import Vnpm.Archive.GitAttributes
import Vnpm.Proofs.GitModules

namespace Vnpm.Archive.GitEncoding

open GitModules

theorem unit16_size (big : Bool) (out : ByteArray) (n : Nat) :
    (unit16 big out n).size = out.size + 2 := by
  cases big <;> simp [unit16, Nat.add_assoc]

theorem unit16_value (n : Nat) (h : n < 65536) :
    n.toUInt8.toNat + 256 * (n / 256).toUInt8.toNat = n := by
  simp only [Nat.toUInt8,UInt8.toNat_ofNat']
  omega

theorem unit16_bytes (big : Bool) (out : ByteArray) (n : Nat) :
    (unit16 big out n).data.toList = out.data.toList ++
      (if big then [(n / 256).toUInt8,n.toUInt8] else [n.toUInt8,(n / 256).toUInt8]) := by
  cases big <;> simp [unit16,ByteArray.data_push]

theorem unit32_size (big : Bool) (out : ByteArray) (n : Nat) :
    (unit32 big out n).size = out.size + 4 := by
  cases big <;> simp [unit32,unit16_size, Nat.add_assoc]

theorem surrogate_pair (big : Bool) (out : ByteArray) (c : Char)
    (lo : 65536 ≤ c.toNat) (hi : c.toNat ≤ 0x10ffff) :
    ∃ high low, 0xd800 ≤ high ∧ high < 0xdc00 ∧ 0xdc00 ≤ low ∧ low < 0xe000 ∧
      c.toNat = 65536 + (high - 0xd800) * 1024 + (low - 0xdc00) ∧
      scalar ⟨false,big,false⟩ out c = unit16 big (unit16 big out high) low := by
  refine ⟨0xd800 + (c.toNat - 65536) / 1024, 0xdc00 + (c.toNat - 65536) % 1024,
    by omega,by omega,by omega,by omega,by omega,?_⟩
  simp [scalar,Nat.not_lt.mpr lo]

theorem scalar_size (f : Wide) (out : ByteArray) (c : Char) :
    (scalar f out c).size = width f out.size c := by
  cases h : f.utf32 <;> by_cases hc : c.toNat < 65536 <;>
    simp [scalar,h,hc,width,unit16_size,unit32_size,Nat.add_assoc] <;> omega

theorem fold_size (f : Wide) (out : ByteArray) (xs : List Char) :
    (xs.foldl (scalar f) out).size = xs.foldl (width f) out.size := by
  induction xs generalizing out with
  | nil => rfl
  | cons c xs ih => rw [List.foldl_cons,ih,scalar_size,List.foldl_cons]

theorem encode_size (f : Wide) (s : String) : (encode f s).size = size f s := by
  simp only [encode,size,String.foldl_eq_foldl_toList,fold_size]

theorem unchanged_invalid (name : String) (raw : ByteArray) (left : Balance)
    (bad : String.fromUTF8? raw = none) : convert name raw left = some (raw,left) := by
  unfold convert
  split
  · rfl
  · cases wide name <;> simp [bad]

theorem convert_accounted (name : String) (raw out : ByteArray) (left next : Balance)
    (h : convert name raw left = some (out,next)) :
    left.bytes = next.bytes + (out.size - raw.size) ∧ left.modules = next.modules := by
  unfold convert at h
  split at h
  · simp at h; simp [← h.1,← h.2]
  · cases hw : wide name with
    | none => simp [hw] at h; simp [← h.1,← h.2]
    | some f =>
      cases hs : String.fromUTF8? raw with
      | none => simp [hw,hs] at h; simp [← h.1,← h.2]
      | some s =>
        simp [hw,hs,Option.bind_eq_some_iff] at h
        obtain ⟨budget,rfl⟩ := h
        simpa [encode_size] using accounted budget

end Vnpm.Archive.GitEncoding

namespace Vnpm.Archive.GitAttributes

theorem encoding_framing (path actual value : String) (tail : List String) (name : String) (rest : List String)
    (ok : takeEncoding path (actual :: "working-tree-encoding" :: value :: tail) = .ok (name,rest)) :
    actual = path ∧ value ≠ "set" ∧ tail = rest ∧
    name = (if value = "unset" ∨ value = "unspecified" then "" else value) := by
  simp only [takeEncoding,ne_eq,bne_iff_ne,beq_iff_eq,Bool.or_eq_true] at ok
  split at ok
  · exact nomatch ok
  · split at ok
    · exact nomatch ok
    · simp only [Except.ok.injEq,Prod.mk.injEq] at ok
      grind

end Vnpm.Archive.GitAttributes
