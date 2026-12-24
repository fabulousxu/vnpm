import Vnpm.Api.ArbWorkspaceMap

namespace Vnpm.Api.ArbWorkspaceMap

theorem reinclude_sublist (rows : List (String × Bool)) :
    List.Sublist (reinclude rows) (rows.map Prod.fst) := by
  induction rows using Workspaces.reinclude.induct with
  | case1 => exact .slnil
  | case2 _ next rest ih => exact .cons _ (.cons_cons next.1 ih)
  | case3 _ => exact .cons _ .slnil
  | case4 name rest ih => exact .cons_cons name ih

theorem preserved (rows : List (String × Bool)) (name : String)
    (h : (name, false) ∈ rows) : name ∈ reinclude rows := by
  induction rows using Workspaces.reinclude.induct with
  | case1 => simp at h
  | case2 _ next rest ih =>
    simp [reinclude] at h ⊢
    rcases h with eq | later
    · left; rw [← eq]
    · exact .inr (ih later)
  | case3 _ => simp at h
  | case4 key rest ih =>
    simp [reinclude] at h ⊢
    grind

theorem retained_neighbor (name next : String) (b : Bool) (rest : List (String × Bool)) :
    reinclude ((name,true) :: (next,b) :: rest) = next :: reinclude rest := by rfl

theorem included_iff (groups : List (List String)) (negative : List String) (path : String) :
    path ∈ ordered groups negative ↔ (∃ xs ∈ groups, path ∈ xs) ∧ path ∉ negative := by
  unfold ordered
  rw [List.mem_filter,List.mem_flatten]
  simp

theorem no_extras (groups : List (List String)) (negative : List String) :
    List.Sublist (ordered groups negative) groups.flatten := by exact List.filter_sublist

theorem rejected (groups : List (List String)) (negative : List String) (path : String)
    (h : path ∈ negative) : path ∉ ordered groups negative := by
  simp [included_iff,h]

theorem declared_order (left right : List (List String)) (negative : List String) :
    ordered (left ++ right) negative = ordered left negative ++ ordered right negative := by
  simp [ordered]

theorem repeat_match (group : List String) (negative : List String) :
    ordered [group, group] negative = ordered [group] negative ++ ordered [group] negative :=
  declared_order [group] [group] negative

theorem first_token (raw : String) :
    plan (.arr [.str "patterns",.arr [.str raw]]) =
      .ok (.arr [.bool true,.arr [.arr [.bool (Workspaces.classify raw).1,
        .str (Workspaces.classify raw).2]]]) := by rfl

theorem invalid_group (rest : List Json) (negative : List Json) :
    plan (.arr [.str "order",.arr (.null :: rest),.arr negative]) = .error invalid := by rfl

end Vnpm.Api.ArbWorkspaceMap
