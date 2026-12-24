import Vnpm.Graph.Dependency
import Vnpm.Proofs.Nfkd

namespace Vnpm.JS.Lower

theorem wide_fixed (c : Char) (wide : ¬ c.toNat < 128) : c.toLower = c := by
  unfold Char.toLower
  split
  · rename_i h
    have le : c.toNat ≤ 90 := UInt32.le_iff_toNat_le.mp h.2
    omega
  · rfl

theorem small_fold (c : Char) (small : c.toNat < 128) : c.toLower.toNat < 128 := by
  have table : ∀ i : Fin 128, (Char.ofNat i).toLower.toNat < 128 := by decide +kernel
  simpa using table ⟨c.toNat,small⟩

theorem fold_cases {c d : Char} (h : c.toLower = d.toLower) :
    c = d ∨ (c.toNat < 128 ∧ d.toNat < 128) := by
  by_cases hc : c.toNat < 128 <;> by_cases hd : d.toNat < 128
  · exact .inr ⟨hc,hd⟩
  · rw [wide_fixed d hd] at h
    exact (hd (h ▸ small_fold c hc)).elim
  · rw [wide_fixed c hc] at h
    exact (hc (h.symm ▸ small_fold d hd)).elim
  · exact .inl (by rwa [wide_fixed c hc,wide_fixed d hd] at h)

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem classify_fold (c : Char) : classify c = classify c.toLower := by
  by_cases small : c.toNat < 128
  · have table : ∀ i : Fin 128, classify (Char.ofNat i) =
        classify (Char.ofNat i).toLower := by decide +kernel
    simpa using table ⟨c.toNat,small⟩
  · rw [wide_fixed c small]

theorem classify_congr {c d : Char} (h : c.toLower = d.toLower) :
    classify c = classify d := by
  rw [classify_fold c,h,← classify_fold d]

theorem one_ascii (c : Char) (cs : List Char) (p : Bool) (small : c.toNat < 128) :
    one p c cs = [c.toLower] := by
  have dot : c ≠ 'İ' := by rintro rfl; exact (by decide : ¬ 'İ'.toNat < 128) small
  have sigma : c ≠ 'Σ' := by rintro rfl; exact (by decide : ¬ 'Σ'.toNat < 128) small
  simp [one,simple,small,dot,sigma]

theorem following_congr {xs ys : List Char}
    (h : xs.map Char.toLower = ys.map Char.toLower) : following xs = following ys := by
  induction xs generalizing ys with
  | nil => cases ys <;> simp_all
  | cons c cs ih =>
    cases ys with
    | nil => simp at h
    | cons d ds =>
      simp only [List.map_cons,List.cons.injEq] at h
      rw [following,following,classify_congr h.1,ih h.2]

theorem loop_congr {xs ys : List Char} (p : Bool)
    (h : xs.map Char.toLower = ys.map Char.toLower) :
    loop p [] xs = loop p [] ys := by
  induction xs generalizing ys p with
  | nil => cases ys <;> simp_all
  | cons c cs ih =>
    cases ys with
    | nil => simp at h
    | cons d ds =>
      simp only [List.map_cons,List.cons.injEq] at h
      have carry : next p c = next p d := by rw [next,next,classify_congr h.1]
      rw [loop_cons,loop_cons,carry,ih _ h.2]
      rcases fold_cases h.1 with rfl | ⟨hc,hd⟩
      · rw [one,one,following_congr h.2]
      · rw [one_ascii c cs p hc,one_ascii d ds p hd,h.1]

theorem loop_ascii (xs : List Char) (p : Bool)
    (ascii : (String.ofList xs).utf8ByteSize = xs.length) :
    loop p [] xs = xs.map Char.toLower := by
  induction xs generalizing p with
  | nil => rfl
  | cons c cs ih =>
    rw [String.ofList_cons,String.utf8ByteSize_append,String.utf8ByteSize_singleton,List.length_cons] at ascii
    have := bytes_ge_length cs
    have := c.utf8Size_pos
    have width : c.utf8Size = 1 := by omega
    have small : c.toNat ≤ 127 := UInt32.le_iff_toNat_le.mp (Char.utf8Size_eq_one_iff.mp width)
    rw [loop_cons,one_ascii c cs p (by omega),ih _ (by omega)]
    rfl

theorem lower_loop (s : String) : (lower s).toList = loop false [] s.toList := by
  unfold lower
  split
  · rename_i ascii
    rw [String.toLower,String.toList_map]
    exact (loop_ascii s.toList false (by simpa [String.length_toList] using ascii)).symm
  · exact String.toList_ofList

end Vnpm.JS.Lower

namespace Vnpm.JS.Nfkd
open Lower

theorem decompose_congr {xs ys : List Char} (h : xs.map Char.toLower = ys.map Char.toLower) :
    (xs.flatMap scalar).map Char.toLower = (ys.flatMap scalar).map Char.toLower := by
  induction xs generalizing ys with
  | nil => cases ys <;> simp_all
  | cons c cs ih =>
    cases ys with
    | nil => simp at h
    | cons d ds =>
      simp only [List.map_cons,List.cons.injEq] at h
      rw [List.flatMap_cons,List.flatMap_cons,List.map_append,List.map_append,ih h.2]
      rcases fold_cases h.1 with rfl | ⟨hc,hd⟩
      · rfl
      · have a : scalar c = [c] := by rw [scalar,translate,ite_eq_left (by omega)]
        have b : scalar d = [d] := by rw [scalar,translate,ite_eq_left (by omega)]
        simp only [a,b,List.map_cons,h.1]

theorem go_congr {xs ys : List Char} (out marks : List Char)
    (h : xs.map Char.toLower = ys.map Char.toLower) :
    (go out marks xs).map Char.toLower = (go out marks ys).map Char.toLower := by
  induction xs generalizing ys out marks with
  | nil => cases ys <;> simp_all
  | cons c cs ih =>
    cases ys with
    | nil => simp at h
    | cons d ds =>
      simp only [List.map_cons,List.cons.injEq] at h
      rw [go,go]
      rcases fold_cases h.1 with rfl | ⟨hc,hd⟩
      · split <;> exact ih _ _ h.2
      · have a : rank c = 0 := by rw [rank,ite_eq_left (by omega)]
        have b : rank d = 0 := by rw [rank,ite_eq_left (by omega)]
        simp only [a,b,beq_self_eq_true,ite_true]
        rw [go_prepend cs,go_prepend ds]
        simp only [List.reverse_cons,List.map_append,List.map_cons,h.1,ih [] [] h.2]

theorem normalize_congr {s t : String} (h : s.toLower = t.toLower) :
    (normalize s).toLower = (normalize t).toLower := by
  simp only [← String.toList_inj,String.toLower,String.toList_map] at h ⊢
  rw [normalize_eq,normalize_eq]
  exact go_congr [] [] (decompose_congr h)

theorem mapKey_congr {s t : String} (h : s.toLower = t.toLower) :
    mapKey s = mapKey t := by
  have folded := normalize_congr h
  simp only [← String.toList_inj,String.toLower,String.toList_map] at folded
  rw [← String.toList_inj,mapKey,mapKey,lower_loop,lower_loop]
  exact loop_congr false folded

end Vnpm.JS.Nfkd

namespace Vnpm.Graph

/-- Every collision under the old ASCII-only key is retained, including
    names with non-ASCII characters and context-sensitive lowercasing. -/
theorem slotKey_congr {s t : String} (h : s.toLower = t.toLower) : slotKey s = slotKey t :=
  JS.Nfkd.mapKey_congr h

theorem Dependency.indexKey_of_key {a b : Dependency} (h : a.key = b.key) :
    a.indexKey = b.indexKey := by
  rw [indexKey_eq,indexKey_eq]
  apply slotKey_congr
  rwa [key_eq,key_eq] at h

end Vnpm.Graph
