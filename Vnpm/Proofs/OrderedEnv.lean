import Vnpm.Config.OrderedEnv
import Vnpm.Proofs.StringKeys

namespace Vnpm.Config.Environment

variable {α : Type}

theorem ordered_table (base updates : List (String × α)) (key : String) :
    (Std.HashMap.ofList (base.reverse ++ updates))[key]? =
      (updates.reverse ++ base).lookup key := by
  rw [Std.HashMap.ofList_eq_insertMany_empty,Std.HashMap.getElem?_insertMany_list]
  simp only [List.findSomeRev?_eq_findSome?_reverse,List.reverse_append,
    List.reverse_reverse,Std.HashMap.getElem?_empty,Option.or_none]
  generalize updates.reverse ++ base = xs
  induction xs with
  | nil => rfl
  | cons p xs ih =>
    rcases p with ⟨k,v⟩
    by_cases h : k = key
    · subst k; simp [List.findSome?]
    · simp [List.findSome?, List.lookup_cons, h, beq_eq_false_iff_ne.mpr (Ne.symm h)] at ih ⊢
      exact ih

theorem ordered_spec (base updates : List (String × α)) :
    ordered base updates =
      ((base ++ updates).map Prod.fst).eraseDups.filterMap fun k =>
        ((updates.reverse ++ base).lookup k).map (fun v => (k,v)) := by
  simp only [ordered, StringKeys.distinct_eq, ordered_table]

theorem ordered_present (base updates : List (String × α)) (key : String) :
    (updates.reverse ++ base).lookup key ≠ none ↔ key ∈ (base ++ updates).map Prod.fst := by
  rw [ne_eq, List.lookup_eq_none_iff]
  simp [List.mem_map, or_comm, exists_or]

theorem assigned_keys (tab : String → Option α) (names : List String)
    (all : ∀ k ∈ names, tab k ≠ none) :
    (names.filterMap (fun k => (tab k).map (fun v => (k,v)))).map Prod.fst = names := by
  induction names with
  | nil => rfl
  | cons k ks ih =>
    obtain ⟨v,h⟩ := Option.ne_none_iff_exists'.mp (all k (by simp))
    simp only [List.filterMap_cons, h, Option.map_some, List.map_cons]
    exact congrArg (List.cons k) (ih (fun x hx => all x (.tail _ hx)))

theorem assigned_lookup (tab : String → Option α) (names : List String) (key : String)
    (present : tab key ≠ none → key ∈ names) :
    (names.filterMap (fun k => (tab k).map (fun v => (k,v)))).lookup key = tab key := by
  induction names with
  | nil => simp at present; exact present.symm
  | cons k ks ih =>
    by_cases eq : key = k
    · subst k
      cases found : tab key with
      | none =>
        simp only [List.filterMap_cons, found, Option.map_none]
        exact (ih (by simp [found])).trans found
      | some v => simp [found]
    · have tail := ih (fun ok => (List.mem_cons.mp (present ok)).resolve_left eq)
      cases h : tab k <;> simp only [List.filterMap_cons, h, Option.map_none, Option.map_some,
        List.lookup_cons, beq_eq_false_iff_ne.mpr eq, tail]

theorem ordered_keys (base updates : List (String × α)) :
    (ordered base updates).map Prod.fst = ((base ++ updates).map Prod.fst).eraseDups := by
  rw [ordered_spec]
  exact assigned_keys _ _ fun k h =>
    (ordered_present base updates k).mpr (List.mem_eraseDups.mp h)

theorem ordered_nodup (base updates : List (String × α)) :
    ((ordered base updates).map Prod.fst).Nodup := by
  rw [ordered_keys, ← StringKeys.distinct_eq]
  exact StringKeys.distinct_nodup _

theorem ordered_lookup (base updates : List (String × α)) (key : String) :
    (ordered base updates).lookup key = (updates.reverse.lookup key).or (base.lookup key) := by
  rw [ordered_spec, ← List.lookup_append]
  exact assigned_lookup _ _ _ fun ok =>
    List.mem_eraseDups.mpr ((ordered_present base updates key).mp ok)

theorem only_lookup (rows : List (String × α)) (key : String) (v : α)
    (unique : (rows.map Prod.fst).Nodup) (lookup : rows.lookup key = some v) :
    rows.filter (·.1 == key) = [(key,v)] := by
  induction rows with
  | nil => contradiction
  | cons p rest ih =>
    obtain ⟨k,x⟩ := p
    rw [List.map_cons, List.nodup_cons] at unique
    by_cases eq : k = key
    · subst k
      simp at lookup
      subst x
      have none : rest.filter (·.1 == key) = [] := by
        apply List.filter_eq_nil_iff.mpr
        intro a ha eqn
        exact unique.1 (List.mem_map.mpr ⟨a,ha,beq_iff_eq.mp eqn⟩)
      simp [none]
    · simp only [List.lookup_cons, beq_eq_false_iff_ne.mpr (Ne.symm eq)] at lookup
      simp [eq, ih unique.2 lookup]

theorem distinct_unique {xs : List String} (unique : xs.Nodup) :
    StringKeys.distinct xs = xs := by
  rw [← List.reverse_reverse xs] at unique ⊢
  generalize xs.reverse = items at unique ⊢
  induction items with
  | nil => rfl
  | cons k ks ih =>
    rw [List.reverse_cons, StringKeys.distinct_snoc]
    rw [List.reverse_cons, List.nodup_append] at unique
    have absent : k ∉ ks.reverse := fun h => unique.2.2 _ h k (by simp) rfl
    rw [ite_eq_right absent, ih unique.1]

theorem lookup_of_unique {rows : List (String × α)} {k : String} {v : α}
    (unique : (rows.map Prod.fst).Nodup) (member : (k,v) ∈ rows) :
    rows.lookup k = some v := by
  induction rows with
  | nil => contradiction
  | cons p rest ih =>
    obtain ⟨name,value⟩ := p
    rw [List.map_cons, List.nodup_cons] at unique
    rcases List.mem_cons.mp member with e | h
    · cases e; simp
    have ne : k ≠ name := by
      rintro rfl
      exact unique.1 (List.mem_map.mpr ⟨_,h,rfl⟩)
    simp only [List.lookup_cons, beq_eq_false_iff_ne.mpr ne, ih unique.2 h]

theorem read_all (rows : List (String × α)) (tab : String → Option α)
    (hit : ∀ k v, (k,v) ∈ rows → tab k = some v) :
    (rows.map Prod.fst).filterMap (fun k => (tab k).map fun v => (k,v)) = rows := by
  induction rows with
  | nil => rfl
  | cons p rest ih =>
    obtain ⟨k,v⟩ := p
    simp only [List.map_cons,List.filterMap_cons,hit k v (.head _),Option.map_some]
    exact congrArg (List.cons (k,v)) (ih fun a b h => hit a b (.tail _ h))

theorem ordered_existing (rows : List (String × α)) (key : String) (value : α)
    (unique : (rows.map Prod.fst).Nodup) (same : rows.lookup key = some value) :
    ordered rows [(key,value)] = rows := by
  have present : key ∈ rows.map Prod.fst := by
    obtain ⟨a,b,eq,_⟩ := List.lookup_eq_some_iff.mp same
    simp [eq]
  rw [ordered_spec, List.map_append, ← StringKeys.distinct_eq]
  simp only [List.map_cons,List.map_nil,List.reverse_singleton]
  rw [StringKeys.distinct_snoc, ite_eq_left present, distinct_unique unique]
  apply read_all
  intro k v h
  have found := lookup_of_unique unique h
  by_cases eq : k = key
  · subst k; simp [← same,found]
  · simp only [List.singleton_append,List.lookup_cons, beq_eq_false_iff_ne.mpr eq, found]

end Vnpm.Config.Environment
