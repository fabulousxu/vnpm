import Vnpm.Api.ArbDedupe

namespace Vnpm.Api.ArbDedupe
open Install.Command

theorem get_after_fold (names : List String) (key : String) (start : Std.HashMap String Nat) :
    (names.foldl addName start).getD key 0 = start.getD key 0 + names.count key := by
  induction names generalizing start with
  | nil => simp
  | cons x xs ih =>
    rw [List.foldl_cons,ih,List.count_cons]
    simp only [addName,Std.HashMap.getD_insert]
    by_cases h : x = key
    · subst x
      simp
      omega
    · simp [h]

theorem counts_exact (names : List String) (key : String) :
    (multiplicities names).getD key 0 = names.count key := by
  simp [multiplicities,get_after_fold]

theorem names_exact (names : List String) (key : String) :
    key ∈ duplicateNames names ↔ 1 < names.count key := by
  simp only [duplicateNames, List.mem_filter, List.mem_eraseDups, counts_exact, repeated,
    decide_eq_true_eq]
  exact ⟨And.right, fun h => ⟨List.count_pos_iff.mp (by omega), h⟩⟩

theorem tree_exact (tree : Graph.Tree) (name : String) :
    name ∈ duplicates tree ↔ 1 < (tree.all.map (·.name)).count name := by
  exact names_exact _ name

theorem order_preserved (names : List String) :
    (duplicateNames names).Sublist names.eraseDups :=
  List.filter_sublist

theorem size_roundtrip (n : Nat) : cardinality (.num n) = some n := by
  rfl

theorem decode_sizes (sizes : List Nat) :
    (sizes.map fun (n : Nat) => Json.num n).mapM cardinality = some sizes := by
  induction sizes with
  | nil => rfl
  | cons n ns ih =>
    rw [List.map_cons,List.mapM_cons,size_roundtrip,ih]
    rfl

theorem plan_sizes (sizes : List Nat) :
    plan (.arr (sizes.map fun (n : Nat) => Json.num n)) = .ok (selection sizes) := by
  simp only [plan,decode_sizes]
  rfl

theorem reject_size (v : Json) (tail : List Json) (h : cardinality v = none) :
    plan (.arr (v :: tail)) = .error invalid := by
  simp [plan,List.mapM_cons,h]
  rfl

theorem keep_length (sizes : List Nat) :
    ((selection sizes).get "keep").items.length = sizes.length := by
  change (sizes.map (Json.bool ∘ repeated)).length = _
  simp

theorem keep_at (sizes : List Nat) (i : Nat) (h : i < sizes.length) :
    ((selection sizes).get "keep").items[i]'(by rwa [keep_length]) =
      .bool (decide (1 < sizes[i])) := by
  change (sizes.map (Json.bool ∘ repeated))[i]'(by simpa using h) = _
  rw [List.getElem_map]
  rfl

/-- Applying the returned mask to an inventory enumerated in key order
    selects the CLI update list, including when second occurrences
    arrive in a different order than the first ones. -/
theorem selected_keys (keys : List String) (size : String → Nat) :
    ((keys.zip ((selection (keys.map size)).get "keep").items).filterMap fun (key,flag) =>
      match flag with | .bool true => some key | _ => none) = keys.filter (fun key => repeated (size key)) := by
  change ((keys.zip ((keys.map size).map (Json.bool ∘ repeated))).filterMap _) = _
  induction keys with
  | nil => rfl
  | cons k ks ih =>
    rw [List.map_cons, List.map_cons, List.zip_cons_cons, List.filterMap_cons, List.filter_cons, ih]
    simp only [Function.comp_apply]
    cases repeated (size k) <;> simp

theorem cli_agrees (names : List String) :
    let keys := names.eraseDups
    let sizes := keys.map (fun key => names.count key)
    ((keys.zip ((selection sizes).get "keep").items).filterMap fun (key,flag) =>
      match flag with | .bool true => some key | _ => none) = duplicateNames names := by
  dsimp only
  rw [selected_keys]
  simp [duplicateNames, counts_exact]

end Vnpm.Api.ArbDedupe
