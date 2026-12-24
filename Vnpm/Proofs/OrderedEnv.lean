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

end Vnpm.Config.Environment
