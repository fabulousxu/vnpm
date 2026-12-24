import Vnpm.Data.Collate

namespace Vnpm.Collate

theorem le_iff (a b : Key) : le a b = true ↔
    a.primary ≤ b.primary ∧ (a.primary = b.primary → a.upper ≤ b.upper) := by
  by_cases same : a.primary = b.primary
  · simp [le,same]
  · simp [le,same]

theorem le_refl (a : Key) : le a a = true := by
  simp [le]

theorem le_trans (a b c : Key) (ab : le a b = true) (bc : le b c = true) :
    le a c = true := by
  obtain ⟨p,up⟩ := (le_iff _ _).mp ab
  obtain ⟨q,uq⟩ := (le_iff _ _).mp bc
  refine (le_iff _ _).mpr ⟨Std.le_trans p q, fun eq => ?_⟩
  have first : a.primary = b.primary := Std.le_antisymm p (by rwa [eq])
  exact Std.le_trans (up first) (uq (first.symm.trans eq))

theorem le_total (a b : Key) : (le a b || le b a) = true := by
  rw [Bool.or_eq_true, le_iff, le_iff]
  by_cases same : a.primary = b.primary
  · simpa [same] using (show a.upper ≤ b.upper ∨ b.upper ≤ a.upper from Std.le_total)
  · simpa [same, Ne.symm same] using (show a.primary ≤ b.primary ∨ b.primary ≤ a.primary from Std.le_total)

theorem le_antisymm (a b : Key) (ab : le a b = true) (ba : le b a = true) :
    a = b := by
  obtain ⟨p,up⟩ := (le_iff _ _).mp ab
  obtain ⟨q,uq⟩ := (le_iff _ _).mp ba
  have first := Std.le_antisymm p q
  have second := Std.le_antisymm (up first) (uq first.symm)
  cases a
  cases b
  exact Key.mk.injEq .. |>.mpr ⟨first,second⟩

variable {α : Type}

theorem sortBy_perm (items : List α) (name : α → String) :
    (sortBy items name).Perm items := by
  have perm := (List.mergeSort_perm (items.map fun x => (key (name x),x))
    (fun a b => le a.1 b.1)).map Prod.snd
  simpa [sortBy,List.map_map,Function.comp_def] using perm

theorem sortBy_ordered (items : List α) (name : α → String) :
    (sortBy items name).Pairwise (fun a b => le (key (name a)) (key (name b)) = true) := by
  let tagged := items.map fun x => (key (name x),x)
  let before := fun a b : Key × α => le a.1 b.1
  have agrees (x : Key × α) (mem : x ∈ tagged.mergeSort before) : key (name x.2) = x.1 := by
    obtain ⟨v,_,rfl⟩ := List.mem_map.mp (List.mem_mergeSort.mp mem)
    rfl
  rw [sortBy,List.pairwise_map]
  have ordered := List.pairwise_mergeSort (le := before)
    (fun a b c => le_trans a.1 b.1 c.1) (fun a b => le_total a.1 b.1) tagged
  apply List.Pairwise.imp_of_mem _ ordered
  intro a b ha hb h
  rw [agrees a ha, agrees b hb]
  exact h

theorem sortBy_stable (name : α → String) {items : List α} {a b : α}
    (same : key (name a) = key (name b)) (prior : [a,b].Sublist items) :
    [a,b].Sublist (sortBy items name) := by
  let tag := fun x => (key (name x),x)
  let before := fun a b : Key × α => le a.1 b.1
  have ok : before (tag a) (tag b) = true := by simp [tag,before,same,le_refl]
  have sub : [tag a,tag b].Sublist (items.map tag) := prior.map tag
  exact (List.pair_sublist_mergeSort (le := before)
    (fun a b c => le_trans a.1 b.1 c.1) (fun a b => le_total a.1 b.1) ok sub).map Prod.snd

/-- Decode the two weights of a printable ASCII character. The
    punctuation ranks use the range immediately below the digits. -/
def original (p : Char × Char) : Char :=
  if p.1.toNat < 48 then punctuation.toList[p.1.toNat - 1]?.getD ' '
  else if p.2 == '1' then p.1.toUpper else p.1

theorem original_weight (c : Char) (lo : 32 ≤ c.toNat) (hi : c.toNat ≤ 126) :
    original (weight c, if c.isUpper then '1' else '0') = c := by
  have inverse : (List.range' 32 95).all (fun n =>
      let x := Char.ofNat n
      original (weight x, if x.isUpper then '1' else '0') == x) = true := by decide
  have mem : c.toNat ∈ List.range' 32 95 :=
    List.mem_range'.mpr ⟨c.toNat - 32, by omega, by omega⟩
  simpa using List.all_eq_true.mp inverse _ mem

def recover (k : Key) : List Char := (k.primary.toList.zip k.upper.toList).map original

theorem recover_key (s : String) (ok : ∀ c ∈ s.toList, 32 ≤ c.toNat ∧ c.toNat ≤ 126) :
    recover (key s) = s.toList := by
  simp only [recover, key, String.toList_ofList, List.zip_map', List.map_map]
  conv => rhs; rw [← List.map_id s.toList]
  apply List.map_congr_left
  intro c h
  exact original_weight c (ok c h).1 (ok c h).2

theorem key_injective {a b : String} (left : ∀ c ∈ a.toList, 32 ≤ c.toNat ∧ c.toNat ≤ 126)
    (right : ∀ c ∈ b.toList, 32 ≤ c.toNat ∧ c.toNat ≤ 126) (same : key a = key b) : a = b := by
  apply String.toList_inj.mp
  rw [← recover_key a left, ← recover_key b right, same]

end Vnpm.Collate
