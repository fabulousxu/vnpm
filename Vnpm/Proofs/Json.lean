import Vnpm.Data.Json

namespace Vnpm.Json

theorem lookup_put (key : String) (value : Json) (xs : Fields) :
    (put key value xs).lookup key = some value := by
  induction xs with
  | nil => simp [put]
  | cons entry rest ih =>
    rcases entry with ⟨k, v⟩
    by_cases h : key = k
    · subst k; simp [put]
    · simp [List.lookup_cons, put, beq_eq_false_iff_ne.mpr h, ih]

theorem lookup_put_other {key other : String} (hne : other ≠ key) (value : Json) (xs : Fields) :
    (put key value xs).lookup other = xs.lookup other := by
  induction xs with
  | nil => simp [put, hne]
  | cons entry rest ih =>
    rcases entry with ⟨k, v⟩
    by_cases h : key = k
    · subst k; simp [List.lookup_cons, put, beq_eq_false_iff_ne.mpr hne]
    · simp [List.lookup_cons, put, h, ih]

/-- Appending an entry changes its stored value even when it already
    has a position in the output. -/
theorem objectIndex_snoc (xs : Fields) (entry : String × Json) :
    objectIndex (xs ++ [entry]) = (objectIndex xs).insert entry := by
  simp [objectIndex]

theorem insert_values (s : ObjectIndex) (key : String) (value : Json) :
    (s.insert (key,value)).values = s.values.insert key value := by
  cases seen : s.values.contains key <;> cases shape : index? key <;>
    simp [ObjectIndex.insert, seen, shape]

theorem objectIndex_value (xs : Fields) (key : String) :
    (objectIndex xs).values[key]? = xs.reverse.lookup key := by
  rw [← List.reverse_reverse xs]
  generalize xs.reverse = ys
  induction ys with
  | nil => simp [objectIndex]
  | cons p ys ih =>
    obtain ⟨k,v⟩ := p
    rw [List.reverse_cons, objectIndex_snoc, insert_values, Std.HashMap.getElem?_insert, ih]
    by_cases eq : key = k
    · simp [eq]
    · simp [List.lookup_cons,beq_eq_false_iff_ne.mpr eq,Ne.symm eq]

theorem objectIndex_seen (xs : Fields) (key : String) :
    (objectIndex xs).values.contains key = true ↔ key ∈ xs.map Prod.fst := by
  rw [← Std.HashMap.isSome_getElem?_eq_contains, objectIndex_value]
  rw [← List.reverse_reverse xs]
  generalize xs.reverse = ys
  simp only [List.reverse_reverse, List.map_reverse, List.mem_reverse]
  induction ys with
  | nil => simp
  | cons p ys ih =>
    obtain ⟨k,v⟩ := p
    by_cases eq : key = k
    · simp [eq]
    · simp only [List.lookup_cons, beq_eq_false_iff_ne.mpr eq, ih, List.map_cons,
        List.mem_cons,eq,false_or]

/-- The reference order keeps the first appearance of each key. -/
def firstKeys (xs : Fields) : List String := (xs.map Prod.fst).eraseDups

theorem firstKeys_snoc (xs : Fields) (k : String) (v : Json) :
    firstKeys (xs ++ [(k,v)]) =
      if k ∈ xs.map Prod.fst then firstKeys xs else firstKeys xs ++ [k] := by
  by_cases seen : k ∈ xs.map Prod.fst <;>
    simp [firstKeys,List.eraseDups_append,List.removeAll,List.elem_eq_contains,
      List.eraseDups_cons,seen]

theorem firstKeys_unique (xs : Fields) : (firstKeys xs).Nodup := by
  rw [← List.reverse_reverse xs]
  generalize xs.reverse = ys
  induction ys with
  | nil => simp [firstKeys]
  | cons p ys ih =>
    obtain ⟨k,v⟩ := p
    rw [List.reverse_cons, firstKeys_snoc]
    split
    · exact ih
    · rename_i newKey
      rw [List.nodup_append]
      refine ⟨ih, by simp, ?_⟩
      intro a ha b hb eq
      rw [List.mem_singleton] at hb
      subst a b
      exact newKey (List.mem_eraseDups.mp ha)

def numericLabel (k : String) : Option (Nat × String) :=
  (index? k).map fun n => (n,k)

def numeric (k : String) : Bool := (index? k).isSome

/-- Before the final sort each bucket is precisely its reversed
    subsequence of the list of first occurrences. -/
theorem objectIndex_layout (xs : Fields) :
    (objectIndex xs).indices = ((firstKeys xs).filterMap numericLabel).reverse ∧
    (objectIndex xs).names = ((firstKeys xs).filter (fun k => !numeric k)).reverse := by
  rw [← List.reverse_reverse xs]
  generalize xs.reverse = ys
  induction ys with
  | nil => simp [objectIndex, firstKeys]
  | cons p ys ih =>
    obtain ⟨k,v⟩ := p
    rw [List.reverse_cons, objectIndex_snoc, firstKeys_snoc]
    by_cases old : k ∈ ys.reverse.map Prod.fst
    · have seen := (objectIndex_seen _ _).mpr old
      rw [ite_eq_left old]
      simp [ObjectIndex.insert,seen,ih.1,ih.2]
    · have unseen : (objectIndex ys.reverse).values.contains k = false := by
        exact Bool.eq_false_iff.mpr fun h => old ((objectIndex_seen _ _).mp h)
      rw [ite_eq_right old]
      cases kind : index? k <;>
        simp [ObjectIndex.insert,unseen,kind,ih.1,ih.2,numericLabel,numeric]

theorem numeric_labels (names : List String) :
    (names.filterMap numericLabel).map Prod.snd = names.filter numeric := by
  induction names with
  | nil => rfl
  | cons k ks ih =>
    cases shape : index? k <;> simp [numericLabel,numeric,shape] at ih ⊢ <;>
      exact ih

theorem objectIndex_order (xs : Fields) :
    (objectIndex xs).keys =
      ((((firstKeys xs).filterMap numericLabel).reverse.mergeSort (fun a b => a.1 <= b.1)).map Prod.snd)
        ++ (firstKeys xs).filter (fun k => !numeric k) := by
  simp [ObjectIndex.keys,(objectIndex_layout xs).1,(objectIndex_layout xs).2]

theorem objectIndex_perm (xs : Fields) : (objectIndex xs).keys.Perm (firstKeys xs) := by
  rw [objectIndex_order]
  apply List.Perm.trans _ (List.filter_append_perm numeric _)
  apply List.Perm.append_right
  rw [← numeric_labels]
  exact ((List.mergeSort_perm ..).trans (List.reverse_perm _)).map _

theorem object_keys (xs : Fields) :
    (object xs).fields.map Prod.fst = (objectIndex xs).keys := by
  simp [object,fields,List.map_map,Function.comp_def]

theorem object_unique (xs : Fields) : ((object xs).fields.map Prod.fst).Nodup := by
  rw [object_keys]
  exact (objectIndex_perm xs).symm.nodup (firstKeys_unique xs)

theorem object_mem (xs : Fields) (key : String) :
    key ∈ (object xs).fields.map Prod.fst ↔ key ∈ xs.map Prod.fst := by
  rw [object_keys, (objectIndex_perm xs).mem_iff, firstKeys, List.mem_eraseDups]

/-- Projecting a table onto a list of keys returns its stored value exactly
    for the names in that list, regardless of their enumeration order. -/
theorem lookup_project (ks : List String) (read : String → Json) (key : String) :
    (ks.map fun k => (k,read k)).lookup key =
      if key ∈ ks then some (read key) else none := by
  induction ks with
  | nil => simp
  | cons k ks ih =>
    by_cases eq : key = k
    · simp [eq]
    · simp [List.lookup_cons,beq_eq_false_iff_ne.mpr eq,eq,ih]

theorem object_lookup (xs : Fields) (key : String) :
    (object xs).fields.lookup key = xs.reverse.lookup key := by
  have listed : key ∈ (objectIndex xs).keys ↔ (objectIndex xs).values[key]?.isSome = true := by
    rw [Std.HashMap.isSome_getElem?_eq_contains, objectIndex_seen, ← object_keys, object_mem]
  simp only [object,fields,lookup_project,Std.HashMap.getD_eq_getD_getElem?,← objectIndex_value]
  split
  · rename_i mem
    obtain ⟨v,atKey⟩ := Option.isSome_iff_exists.mp (listed.mp mem)
    simp [atKey]
  · rename_i missing
    exact (Std.HashMap.getElem?_eq_none fun h =>
      missing (listed.mpr (Std.HashMap.mem_iff_isSome_getElem?.mp h))).symm

theorem object_last (xs : Fields) (key : String) (v : Json) :
    (object (xs ++ [(key,v)])).get? key = some v := by
  rw [get?,object_lookup]
  simp

theorem object_other (xs : Fields) (key other : String) (v : Json) (ne : key ≠ other) :
    (object (xs ++ [(other,v)])).get? key = (object xs).get? key := by
  simp [get?,object_lookup,List.lookup_cons,beq_eq_false_iff_ne.mpr ne]

/-- Numeric keys form a nondecreasing block by their numeric indices.
    Ordinary names then follow in first-occurrence order. -/
theorem object_order (xs : Fields) :
    ∃ nums : List (Nat × String),
      (object xs).fields.map Prod.fst =
        nums.map Prod.snd ++ (firstKeys xs).filter (fun k => !numeric k) ∧
      (∀ p ∈ nums, index? p.2 = some p.1) ∧
      nums.Pairwise (fun a b => a.1 ≤ b.1) := by
  rw [object_keys, objectIndex_order]
  refine ⟨_,rfl,?_,?_⟩
  · intro p mem
    obtain ⟨k, _, h⟩ := List.mem_filterMap.mp (List.mem_reverse.mp (List.mem_mergeSort.mp mem))
    unfold numericLabel at h
    obtain ⟨n, atKey, rfl⟩ := Option.map_eq_some_iff.mp h
    exact atKey
  · simpa only [decide_eq_true_eq] using List.pairwise_mergeSort
      (le := fun (a b : Nat × String) => a.1 <= b.1)
      (fun a b c => by simp only [decide_eq_true_eq]; exact Nat.le_trans)
      (fun a b => by simp [Nat.le_total]) ((firstKeys xs).filterMap numericLabel).reverse

/-- Enumerating a Json object cannot fabricate a key/value pair,
    including when two inputs have the same key. -/
theorem object_member {xs : Fields} {p : String × Json} (mem : p ∈ (object xs).fields) :
    p ∈ xs := by
  obtain ⟨k,hk,rfl⟩ := List.mem_map.mp mem
  have stored : (objectIndex xs).values[k]?.isSome = true := by
    rw [Std.HashMap.isSome_getElem?_eq_contains, objectIndex_seen]
    exact List.mem_eraseDups.mp ((objectIndex_perm xs).mem_iff.mp hk)
  obtain ⟨v,atKey⟩ := Option.isSome_iff_exists.mp stored
  rw [Std.HashMap.getD_eq_getD_getElem?, atKey]
  rw [objectIndex_value] at atKey
  obtain ⟨left,right,eq,_⟩ := List.lookup_eq_some_iff.mp atKey
  apply List.mem_reverse.mp
  rw [eq]
  exact List.mem_append_right _ (List.mem_cons_self ..)

end Vnpm.Json
