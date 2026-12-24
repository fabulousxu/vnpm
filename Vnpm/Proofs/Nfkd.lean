import Vnpm.Data.Nfkd
import Vnpm.Proofs.Lower

namespace Vnpm.JS.Nfkd

open Lower (Interval Ordered checked_ordered)

set_option maxRecDepth 16384 in
set_option maxHeartbeats 8000000 in
theorem codes_ordered : Ordered codes := by
  apply checked_ordered
  simp only [codes, Array.toList_append]
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem ranks_ordered : Ordered ranks := by
  apply checked_ordered
  decide +kernel

def validRange (r : Interval) : Bool :=
  0xa0 ≤ r.first && (r.last < 0xac00 || 0xd7a3 < r.first) &&
    r.base + (r.last - r.first) < 0x110000 + expansions.size &&
    (r.base + (r.last - r.first) < 0xd800 || 0xe000 ≤ r.base)

def validExpansion (seq : List Nat) : Bool :=
  2 ≤ seq.length && seq.length ≤ 18 &&
  seq.all fun n => n < 0xd800 || (0xe000 ≤ n && n < 0x110000)

set_option maxRecDepth 16384 in
set_option maxHeartbeats 10000000 in
theorem ranges_valid : codes.toList.all validRange := by
  simp only [codes, Array.toList_append]
  decide +kernel

set_option maxRecDepth 16384 in
set_option maxHeartbeats 10000000 in
theorem expansions_valid : expansions.toList.all validExpansion := by decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem ranks_valid :
    ranks.toList.all (fun row => 0x300 ≤ row.first && 0 < row.base && row.base ≤ 55) := by
  decide +kernel

theorem code_limits (row : Interval) (n : Nat) (hit : Lower.find codes n = some row) :
    0xa0 ≤ n ∧ (n < 0xac00 ∨ 0xd7a3 < n) ∧
    row.base + (n - row.first) < 0x110000 + expansions.size ∧
    (row.base + (n - row.first) < 0xd800 ∨ 0xe000 ≤ row.base) := by
  obtain ⟨i,found,lo,hi⟩ := (Lower.find_iff _ codes_ordered _ _).mp hit
  have valid := (List.all_eq_true.mp ranges_valid) row (by simpa using Array.mem_of_getElem? found)
  simp only [validRange, Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq] at valid
  omega

theorem expansion_found (row : Interval) (n : Nat) (hit : Lower.find codes n = some row)
    (large : 0x110000 ≤ row.base + (n - row.first)) :
    ∃ seq, expansions[row.base + (n - row.first) - 0x110000]? = some seq ∧
      2 ≤ seq.length ∧ seq.length ≤ 18 ∧
      ∀ m ∈ seq, m < 0xd800 ∨ (0xe000 ≤ m ∧ m < 0x110000) := by
  have limits := code_limits _ _ hit
  have bound : row.base + (n - row.first) - 0x110000 < expansions.size := by omega
  have found := Array.getElem?_eq_getElem bound
  refine ⟨_,found,?_⟩
  have full (seq : List Nat) (lookup : expansions[row.base + (n - row.first) - 0x110000]? = some seq) :
      validExpansion seq :=
    List.all_eq_true.mp expansions_valid _ (by simpa using Array.mem_of_getElem? lookup)
  simpa only [validExpansion, List.all_eq_true, Bool.and_eq_true, Bool.or_eq_true,
    decide_eq_true_eq, and_assoc] using full _ found

theorem rank_iff (c : Char) (k : Nat) (positive : 0 < k) :
    rank c = k ↔ ∃ i : Nat, ∃ r : Interval,
      ranks[i]? = some r ∧ r.first ≤ c.toNat ∧ c.toNat ≤ r.last ∧ r.base = k := by
  constructor
  · unfold rank
    split
    · omega
    · cases h : Lower.find ranks c.toNat with
      | none => simp [Nat.ne_of_lt positive]
      | some row =>
        intro result
        obtain ⟨i,h₁,h₂,h₃⟩ := (Lower.find_iff _ ranks_ordered _ _).mp h
        exact ⟨i,row,h₁,h₂,h₃,result⟩
  · rintro ⟨i,r,found,lo,hi,rfl⟩
    have valid := (List.all_eq_true.mp ranks_valid) r (by simpa using Array.mem_of_getElem? found)
    have lookup := (Lower.find_iff _ ranks_ordered c.toNat r).mpr ⟨i,found,lo,hi⟩
    simp at valid
    have guard : ¬ c.toNat < 0x300 := by omega
    simp [rank,guard,lookup]

theorem before_trans (a b c : Char) (ab : before a b) (bc : before b c) : before a c := by
  simp only [before,decide_eq_true_eq] at *
  omega

theorem before_total (a b : Char) : before a b || before b a := by
  simp only [before,Bool.or_eq_true,decide_eq_true_eq]
  omega

theorem arranged_ordered (xs : List Char) :
    (arrange xs).Pairwise (fun a b => rank a ≤ rank b) := by
  simpa only [arrange,before,decide_eq_true_eq] using
    List.pairwise_mergeSort before_trans before_total xs

theorem arranged_stable (xs : List Char) (a b : Char) (same : rank a = rank b)
    (pair : [a,b].Sublist xs) : [a,b].Sublist (arrange xs) :=
  List.pair_sublist_mergeSort before_trans before_total (by simp [before,same]) pair

theorem arranged_perm (xs : List Char) : (arrange xs).Perm xs :=
  List.mergeSort_perm _ _

theorem flush_order (out marks : List Char) :
    (flush out marks).reverse = out.reverse ++ arrange marks.reverse := by
  simp [flush,List.reverseAux_eq]

theorem go_prepend (xs out marks : List Char) :
    go out marks xs = out.reverse ++ go [] marks xs := by
  induction xs generalizing out marks with
  | nil => simp [go,flush_order]
  | cons c cs ih =>
    rw [go,go]
    split
    · rw [ih,ih (c :: flush [] marks)]
      simp [flush_order]
    · exact ih _ _

theorem go_segment (run rest out marks : List Char)
    (nonzero : ∀ c ∈ run, rank c ≠ 0) :
    go out marks (run ++ rest) = go out (run.reverse ++ marks) rest := by
  induction run generalizing marks with
  | nil => simp
  | cons c cs ih =>
    simp only [List.mem_cons,forall_eq_or_imp] at nonzero
    rw [List.cons_append,go,ite_eq_right (by simpa using nonzero.1), ih _ nonzero.2]
    simp

theorem go_starter (run rest : List Char) (starter : Char)
    (nonzero : ∀ c ∈ run, rank c ≠ 0) (zero : rank starter = 0) :
    go [] [] (run ++ starter :: rest) = arrange run ++ starter :: go [] [] rest := by
  rw [go_segment run _ _ _ nonzero,go,ite_eq_left (by simp [zero]),go_prepend]
  simp [flush_order]

theorem go_final (run : List Char) (nonzero : ∀ c ∈ run, rank c ≠ 0) :
    go [] [] run = arrange run := by
  have := go_segment run [] [] [] nonzero
  simpa [go,flush_order] using this

theorem go_perm (xs out marks : List Char) :
    (go out marks xs).Perm (out.reverse ++ marks.reverse ++ xs) := by
  induction xs generalizing out marks with
  | nil => simpa [go,flush_order] using (arranged_perm marks.reverse).append_left out.reverse
  | cons c cs ih =>
    rw [go]
    split
    · apply (ih _ _).trans
      simpa [flush_order] using
        ((arranged_perm marks.reverse).append_left out.reverse).append_right (c :: cs)
    · simpa using ih out (c::marks)

theorem char_roundtrip (n : Nat) (ok : n.isValidChar) : (Char.ofNat n).toNat = n := by
  simp [Char.ofNat,ok,Char.ofNatAux]

/-- Reconstruct the original Hangul offset from the emitted Jamo. -/
theorem syllable_inverse (i : Nat) (bound : i < 11172) :
    ∃ l v : Char, ∃ tail : List Char, syllable i = l :: v :: tail ∧
    0x1100 ≤ l.toNat ∧ l.toNat ≤ 0x1112 ∧ 0x1161 ≤ v.toNat ∧ v.toNat ≤ 0x1175 ∧
    (tail = [] ∨ ∃ t, tail = [t] ∧ 0x11a8 ≤ t.toNat ∧ t.toNat ≤ 0x11c2) ∧
    588 * (l.toNat - 0x1100) + 28 * (v.toNat - 0x1161) +
      ((tail.head?.map Char.toNat).getD 0x11a7 - 0x11a7) = i := by
  have l := char_roundtrip (0x1100 + i / 588) (by unfold Nat.isValidChar; omega)
  have v := char_roundtrip (0x1161 + i / 28 % 21) (by unfold Nat.isValidChar; omega)
  have t := char_roundtrip (0x11a7 + i % 28) (by unfold Nat.isValidChar; omega)
  by_cases last : i % 28 = 0
  · simp only [syllable,beq_iff_eq,last,↓reduceIte]
    refine ⟨_,_,_,rfl,?_,?_,?_,?_,Or.inl rfl,?_⟩ <;> simp only [l,v,List.head?_nil,
      Option.map_none,Option.getD_none] <;> omega
  · simp only [syllable,beq_iff_eq,last,↓reduceIte]
    refine ⟨_,_,_,rfl,?_,?_,?_,?_,Or.inr ⟨_,rfl,?_,?_⟩,?_⟩ <;>
      simp only [l,v,t,List.head?_cons,Option.map_some,Option.getD_some] <;> omega

theorem translate_width (table : Array Interval) (data : Array (List Nat))
    (valid : data.toList.all validExpansion) (c : Char) :
    1 ≤ (translate table data c).length ∧ (translate table data c).length ≤ 18 := by
  dsimp only [translate]
  split
  · simp
  split
  · dsimp only [syllable]
    split <;> simp
  cases h : Lower.find table c.toNat with
  | none => simp
  | some row =>
    simp only
    split
    · simp
    · split
      · rename_i seq lookup
        have ok := List.all_eq_true.mp valid seq (by simpa using Array.mem_of_getElem? lookup)
        simp only [validExpansion,Bool.and_eq_true,decide_eq_true_eq] at ok
        simp only [List.length_map]
        omega
      · simp

theorem scalar_width (c : Char) :
    1 ≤ (scalar c).length ∧ (scalar c).length ≤ 18 :=
  translate_width codes expansions expansions_valid c

theorem ascii_order (xs : List Char)
    (ascii : (String.ofList xs).utf8ByteSize = xs.length) :
    go [] [] (xs.flatMap scalar) = xs := by
  induction xs with
  | nil => simp [go,flush_order,arrange]
  | cons c cs ih =>
    rw [String.ofList_cons,String.utf8ByteSize_append,String.utf8ByteSize_singleton,List.length_cons] at ascii
    have := Lower.bytes_ge_length cs
    have := c.utf8Size_pos
    have width : c.utf8Size = 1 := by omega
    have small : c.toNat ≤ 127 := UInt32.le_iff_toNat_le.mp (Char.utf8Size_eq_one_iff.mp width)
    have one : scalar c = [c] := by rw [scalar,translate,ite_eq_left (by omega)]
    have zero : rank c = 0 := by rw [rank,ite_eq_left (by omega)]
    rw [List.flatMap_cons,one,List.singleton_append]
    simpa [arrange,ih (by omega)] using
      go_starter [] (cs.flatMap scalar) c (by simp) zero

theorem normalize_eq (s : String) :
    (normalize s).toList = go [] [] (s.toList.flatMap scalar) := by
  unfold normalize
  split
  · rename_i ascii
    exact (ascii_order s.toList (by simpa [String.length_toList] using ascii)).symm
  · exact String.toList_ofList

theorem normalize_perm (s : String) :
    (normalize s).toList.Perm (s.toList.flatMap scalar) := by
  rw [normalize_eq]
  simpa using go_perm (s.toList.flatMap scalar) [] []

theorem normalize_length (s : String) :
    s.length ≤ (normalize s).length ∧ (normalize s).length ≤ 18 * s.length := by
  rw [← String.length_toList, ← String.length_toList (s := normalize s),
      (normalize_perm s).length_eq]
  generalize s.toList = xs
  induction xs with
  | nil => simp
  | cons c cs ih =>
    have := scalar_width c
    rw [List.flatMap_cons, List.length_append, List.length_cons]
    omega

end Vnpm.JS.Nfkd
