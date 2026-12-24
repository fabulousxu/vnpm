import Vnpm.Archive.GitCodePage
import Vnpm.Proofs.GitEncoding

namespace Vnpm.Archive.GitCodePage

open GitModules

theorem ascii (index : Page) (c : Char) (h : c.toNat < index.direct) :
    encode index c = some (.one c.toNat.toUInt8) := by
  simp [encode,h]

theorem full_ascii (cells : ByteArray) (c : Char) (h : c.toNat < 128) :
    encode ⟨cells,128⟩ c = some (.one c.toNat.toUInt8) :=
  ascii _ _ h

theorem indexed (index : Page) (c : Char) (h : index.direct ≤ c.toNat) :
    encode index c = decode (lookup index c.toNat) := by
  simp [encode,Nat.not_lt.mpr h]

theorem decode_one (word : Nat) (hi : word < 256) :
    ∃ a : UInt8, decode word = some (.one a) ∧ a.toNat = word := by
  refine ⟨word.toUInt8,?_,?_⟩
  · simp [decode,show word ≠ 0xffffff by omega,show word ≠ 0xfffffe by omega,hi]
  · simp only [Nat.toUInt8,UInt8.toNat_ofNat']
    omega

theorem empty_iff (word : Nat) : decode word = some .empty ↔ word = 0xfffffe := by
  unfold decode quad
  simp only [beq_iff_eq]
  repeat' first | split | solve | simp_all <;> omega

theorem unmappable_iff (word : Nat) : decode word = none ↔ word = 0xffffff := by
  unfold decode
  simp only [beq_iff_eq]
  repeat' first | split | solve | simp_all

theorem absent_plane (page : Page) (n : Nat) (h : Binary.cell24 page.cells (n / 65536) = 0) :
    decode (lookup page n) = none := by
  rw [unmappable_iff]
  simp [lookup,h]

theorem absent_block (page : Page) (n p : Nat) (h : Binary.cell24 page.cells (n / 65536) = p)
    (lo : 0 < p) (hi : p < 65536)
    (absent : Binary.cell24 Data.planes ((p - 1) * 1024 + n % 65536 / 64) = 0) :
    decode (lookup page n) = none := by
  rw [unmappable_iff]
  simp [lookup,h,Nat.ne_of_gt lo,Nat.not_le.mpr hi,absent]

theorem decode_linear (base offset : Nat) (lo : 65536 ≤ base)
    (hi : base + offset < 0x800000) :
    decode (base + offset) = some (quad (base - 65536 + offset)) := by
  simp [decode,show base + offset ≠ 0xffffff by omega,show base + offset ≠ 0xfffffe by omega,
    show ¬ base + offset < 256 by omega,show ¬ base + offset < 65536 by omega,hi,
    show base + offset - 65536 = base - 65536 + offset by omega]

theorem linear_plane (page : Page) (n p : Nat)
    (h : Binary.cell24 page.cells (n / 65536) = p) (lo : 65536 ≤ p)
    (hi : p + n % 65536 < 0x800000) :
    decode (lookup page n) = some (quad (p - 65536 + n % 65536)) := by
  have w : lookup page n = p + n % 65536 := by
    simp [lookup,h,show p ≠ 0 by omega,lo]
  rw [w]
  exact decode_linear _ _ lo hi

theorem linear_block (page : Page) (n p b : Nat)
    (h : Binary.cell24 page.cells (n / 65536) = p) (lo : 0 < p) (hi : p < 65536)
    (block : Binary.cell24 Data.planes ((p - 1) * 1024 + n % 65536 / 64) = b)
    (limit : 65536 ≤ b) (valid : b + n % 64 < 0x800000) :
    decode (lookup page n) = some (quad (b - 65536 + n % 64)) := by
  have w : lookup page n = b + n % 64 := by
    simp [lookup,h,Nat.ne_of_gt lo,Nat.not_le.mpr hi,block,show b ≠ 0 by omega,limit]
  rw [w]
  exact decode_linear _ _ limit valid

theorem discrete_block (page : Page) (n p b : Nat)
    (h : Binary.cell24 page.cells (n / 65536) = p) (lo : 0 < p) (hi : p < 65536)
    (block : Binary.cell24 Data.planes ((p - 1) * 1024 + n % 65536 / 64) = b)
    (pos : 0 < b) (bound : b < 65536) :
    lookup page n = Binary.cell24 Data.blocks ((b - 1) * 64 + n % 64) := by
  simp [lookup,h,Nat.ne_of_gt lo,Nat.not_le.mpr hi,block,Nat.ne_of_gt pos,Nat.not_le.mpr bound]

theorem decode_two (word : Nat) (lo : 256 ≤ word) (hi : word < 65536) :
    ∃ a b : UInt8, decode word = some (.two a b) ∧ a.toNat * 256 + b.toNat = word := by
  refine ⟨(word / 256).toUInt8, word.toUInt8, ?_, ?_⟩
  · simp [decode,show word ≠ 0xffffff by omega,show word ≠ 0xfffffe by omega,Nat.not_lt.mpr lo,hi]
  · simp only [Nat.toUInt8,UInt8.toNat_ofNat']
    omega

theorem decode_three (word : Nat) (lo : 0x800000 ≤ word) (hi : word < 0xfffffe) :
    ∃ a b c : UInt8, decode word = some (.three a b c) ∧
      (a.toNat * 256 + b.toNat) * 256 + c.toNat = word := by
  refine ⟨(word / 65536).toUInt8,(word / 256).toUInt8,word.toUInt8,?_,?_⟩
  · simp [decode,show word ≠ 0xffffff by omega,show word ≠ 0xfffffe by omega,
      show ¬word < 256 by omega,show ¬word < 65536 by omega,Nat.not_lt.mpr lo]
  · simp only [Nat.toUInt8,UInt8.toNat_ofNat']
    omega

theorem quad_value (i : Nat) (h : i < 126 * 10 * 126 * 10) :
    ∃ a b c d : UInt8, quad i = .four a b c d ∧
      129 ≤ a.toNat ∧ a.toNat ≤ 254 ∧ 48 ≤ b.toNat ∧ b.toNat ≤ 57 ∧
      129 ≤ c.toNat ∧ c.toNat ≤ 254 ∧ 48 ≤ d.toNat ∧ d.toNat ≤ 57 ∧
      (((a.toNat - 129) * 10 + (b.toNat - 48)) * 126 + (c.toNat - 129)) * 10 +
        (d.toNat - 48) = i := by
  unfold quad
  refine ⟨_,_,_,_,rfl,?_⟩
  simp only [Nat.toUInt8, UInt8.toNat_ofNat']
  omega

theorem Code.write_size (code : Code) (out : ByteArray) :
    (code.write out).size = out.size + code.width := by
  cases code <;> simp [Code.write,Code.width,Nat.add_assoc]

theorem empty_skipped (page : Page) (s t : String) (c : Char)
    (zero : encode page c = some .empty) :
    write page (s ++ String.singleton c ++ t) = write page (s ++ t) := by
  simp only [write,String.foldl_eq_foldl_toList,String.toList_append,String.toList_singleton,
    List.foldl_append,List.foldl_cons,List.foldl_nil]
  cases s.toList.foldl (push page) (some .empty) <;> simp [push,zero,Code.write]

theorem count_push (index : Page) (out : Option ByteArray) (c : Char) :
    (push index out c).map ByteArray.size = count index (out.map ByteArray.size) c := by
  cases out <;> cases h : encode index c <;> simp [push,count,h,Code.write_size]

theorem fold_measure (index : Page) (xs : List Char) (out : Option ByteArray) :
    (xs.foldl (push index) out).map ByteArray.size =
      xs.foldl (count index) (out.map ByteArray.size) := by
  induction xs generalizing out with
  | nil => rfl
  | cons x xs ih => rw [List.foldl_cons,List.foldl_cons,ih,count_push]

theorem measured (index : Page) (s : String) :
    (write index s).map ByteArray.size = size index s := by
  simp only [write,size,String.foldl_eq_foldl_toList,fold_measure]
  rfl

theorem fold_missing (index : Page) (xs : List Char) (n : Option Nat) :
    xs.foldl (count index) n = none ↔ n = none ∨ ∃ c ∈ xs, encode index c = none := by
  induction xs generalizing n with
  | nil => simp
  | cons x xs ih =>
    rw [List.foldl_cons,ih]
    cases n <;> cases h : encode index x <;> simp [count,h]

theorem missing (index : Page) (s : String) :
    size index s = none ↔ ∃ c ∈ s.toList, encode index c = none := by
  simp [size,String.foldl_eq_foldl_toList,fold_missing]

theorem fallback (index : Page) (raw : ByteArray) (left : Balance) (s : String)
    (ok : String.fromUTF8? raw = some s) (bad : ∃ c ∈ s.toList, encode index c = none) :
    convert index raw left = some (raw,left) := by
  simp [convert,ok,(missing index s).mpr bad]

theorem invalid (index : Page) (raw : ByteArray) (left : Balance) (bad : String.fromUTF8? raw = none) :
    convert index raw left = some (raw,left) := by
  simp [convert,bad]

theorem insufficient (index : Page) (raw : ByteArray) (left : Balance) (s : String) (n : Nat)
    (ok : String.fromUTF8? raw = some s) (len : size index s = some n) :
    convert index raw left = none ↔ left.bytes < n - raw.size := by
  rw [← measured] at len
  cases h : write index s with
  | none => simp [h] at len
  | some out =>
    have sz : size index s = some n := (measured index s).symm.trans len
    cases r : left.reserve (n - raw.size) 0 with
    | none =>
      have lt := (exhausted _ _ _).mp r
      simp [convert,ok,sz,r]
      omega
    | some next =>
      have eq := (accounted r).1
      simp [convert,ok,sz,r,h]
      omega

theorem convert_accounted (index : Page) (raw out : ByteArray) (left next : Balance)
    (ok : convert index raw left = some (out,next)) :
    left.bytes = next.bytes + (out.size - raw.size) ∧ left.modules = next.modules := by
  cases hs : String.fromUTF8? raw with
  | none => simp [convert,hs] at ok; simp [← ok.1,← ok.2]
  | some s =>
    cases hw : write index s with
    | none =>
      simp [convert,hs,← measured,hw] at ok
      simp [← ok.1,← ok.2]
    | some buf =>
      simp [convert,hs,← measured,hw,Option.bind_eq_some_iff] at ok
      obtain ⟨budget,rfl⟩ := ok
      simpa using accounted budget

end Vnpm.Archive.GitCodePage
