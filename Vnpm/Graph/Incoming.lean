import Vnpm.Graph.Owners
import Vnpm.Proofs.Tree

namespace Vnpm.Graph.Incoming

def push (m : Rows) (edge : Edge) :=
  match edge.dest with
  | none => m
  | some dest => m.alter dest (fun xs => some (edge :: xs.getD []))

theorem push_eq (m : Rows) (edge : Edge) (dest : String) (acc : List Edge)
    (start : m[dest]? = present acc) :
    (push m edge)[dest]? = present (select dest [edge] ++ acc) := by
  cases target : edge.dest with
  | none => simp [push, select, target, start]
  | some pos =>
    by_cases eq : pos = dest
    · subst pos
      cases acc <;> simp [push, select, target, start, present]
    · simp [push, select, target, Std.HashMap.getElem?_alter, eq, start]

theorem fold_eq (m : Rows) (edges : List Edge) (dest : String) (acc : List Edge)
    (start : m[dest]? = present acc) :
    (edges.foldl push m)[dest]? = present ((select dest edges).reverse ++ acc) := by
  induction edges generalizing m acc with
  | nil => exact start
  | cons edge edges ih =>
    rw [List.foldl_cons, ih _ _ (push_eq m edge dest acc start)]
    cases hit : (edge.dest == some dest) <;> simp [select, hit]

theorem reverseEdges_fold (idx : Index) (rows : Rows) :
    Tree.reverseEdges idx rows =
      ((idx.order.flatMap fun loc => rows[loc]?.getD []).foldl push ({} : Rows)
        |>.map (fun _ es => es.reverse)) := by
  let read (edges : List Edge) (m : Rows) : Id Rows :=
    forIn edges m fun edge acc =>
      match edge.dest with
      | some dest => pure (.yield (acc.alter dest fun xs => some (edge :: xs.getD [])))
      | _ => pure (.yield acc)
  have step (edges : List Edge) (m : Rows) : read edges m = pure (edges.foldl push m) := by
    unfold read
    refine Eq.trans (b := forIn edges m fun edge acc => pure (.yield (push acc edge))) ?_ ?_
    · congr 1
      funext edge acc
      cases target : edge.dest <;> simp [push, target]
    · exact List.forIn_pure_yield_eq_foldl (fun edge acc => push acc edge) m
  change Id.run (do
    let m ← forIn idx.order ({} : Rows) fun loc m => do
      let next ← read (rows[loc]?.getD []) m
      pure (.yield next)
    pure (m.map fun _ es => es.reverse)) = _
  simp only [step, pure_bind, List.forIn_pure_yield_eq_foldl, List.foldl_flatMap]
  rfl

theorem reverseEdges_get (idx : Index) (rows : Rows) (dest : String) :
    (Tree.reverseEdges idx rows)[dest]? = present (collect idx.order rows dest) := by
  rw [reverseEdges_fold, Std.HashMap.getElem?_map, fold_eq _ _ dest [] (by simp [present])]
  simp only [List.append_nil, select, List.filter_flatMap]
  change (present (collect idx.order rows dest).reverse).map List.reverse = _
  cases h : collect idx.order rows dest <;> simp [present]


open Vnpm.Graph.Append

def indexProviders (nodes : List (String × Node)) (m : Map (List String)) :=
  nodes.foldl (fun acc pair => register acc pair.1 [(slotKey pair.2.name)]) m

theorem mem_indexProviders (nodes : List (String × Node)) (m : Map (List String))
    (key loc : String) : loc ∈ (indexProviders nodes m)[key]?.getD [] ↔
    (∃ n, (loc, n) ∈ nodes ∧ (slotKey n.name) = key) ∨ loc ∈ m[key]?.getD [] := by
  induction nodes generalizing m with
  | nil => simp [indexProviders]
  | cons pair nodes ih =>
    obtain ⟨pos, n⟩ := pair
    change loc ∈ (indexProviders nodes (register m pos [(slotKey n.name)]))[key]?.getD [] ↔ _
    rw [ih, register_get]
    simp only [List.contains_iff_mem, List.mem_cons, Prod.mk.injEq]
    split <;> grind

/-- A hand-constructed index may use one location under different slot
    names. Full reversal is always available for such input. -/
def capture (idx : Index) (rows entries : Rows) (eq : entries = Tree.reverseEdges idx rows) :
    Option (Stored idx rows) :=
  if ok : idx.slots.all (fun slot loc => idx.nodes[loc]?.all fun n => (slotKey n.name) == slot.2) then
    some {
      entries
      providers := indexProviders idx.nodes.toList {}
      groups := by
        intro key loc
        simp [mem_indexProviders, Std.HashMap.mem_toList_iff_getElem?_eq_some]
      named := by
        intro slot loc n found hit
        obtain ⟨mem, rfl⟩ := Std.HashMap.getElem?_eq_some_iff.mp found
        have h := Std.HashMap.all_eq_true_iff_forall_mem_getElem.mp ok slot mem
        simpa [hit] using h
      inverse := fun dest => eq ▸ reverseEdges_get idx rows dest }
  else none

variable {idx : Index} {rows : Rows}

theorem bound_name (named : Named idx) (src : Node) (d : Dependency) (loc : String)
    (dest : (idx.bind src d).dest = some loc) :
    ∃ n, idx.nodes[loc]? = some n ∧ (slotKey n.name) = d.indexKey := by
  unfold Index.bind Index.bindWith at dest
  cases he : idx.resolve src d with
  | none => simp [he] at dest
  | some pair =>
    obtain ⟨pos, child⟩ := pair
    simp [he] at dest
    subst pos
    obtain ⟨hit, before, after, order, _⟩ := (idx.resolve_iff src d loc child).mp he
    have mem : loc ∈ idx.candidates src d := by simp [order]
    obtain ⟨parent, _, slot⟩ := List.mem_filterMap.mp mem
    exact ⟨child, hit, named (parent, d.indexKey) loc child slot hit⟩

theorem unrequested (s : AppendState idx rows) (named : Named idx)
    (dest : String) (n : Node) (found : idx.nodes[dest]? = some n)
    (loc : String) (absent : ¬(idx.requests loc).contains (slotKey n.name)) :
    select dest (rows[loc]?.getD []) = [] := by
  rw [s.bound]
  cases src : idx.nodes[loc]? with
  | none => simp [select]
  | some node =>
    simp only [select, Option.map_some, Option.getD_some, List.filter_eq_nil_iff]
    intro edge mem
    obtain ⟨d, declared, rfl⟩ := List.mem_map.mp mem
    intro hit
    obtain ⟨provider, seen, name⟩ := bound_name named node d dest (eq_of_beq hit)
    rw [found] at seen
    cases seen
    apply absent
    simp only [Index.requests, src, Option.map_some, Option.getD_some, List.contains_iff_mem, name]
    exact List.mem_map_of_mem declared

theorem collect_owners (s : AppendState idx rows) (named : Named idx)
    (dest : String) (n : Node) (found : idx.nodes[dest]? = some n) :
    collect (s.owners[(slotKey n.name)]?.getD []).reverse rows dest = collect idx.order rows dest := by
  rw [s.exactOwners, List.reverse_reverse]
  generalize idx.order = order
  induction order with
  | nil => rfl
  | cons loc order ih =>
    rw [List.filter_cons]
    simp only [collect, List.flatMap_cons] at ih ⊢
    split
    · simp only [List.flatMap_cons, ih]
    · rename_i absent
      rw [unrequested s named dest n found loc absent, List.nil_append, ih]

def appendEdge (m : Rows) (edge : Edge) :=
  match edge.dest with
  | none => m
  | some dest => m.alter dest (fun xs => some (xs.getD [] ++ [edge]))

theorem appendEdge_get (m : Rows) (edge : Edge) (dest : String) (acc : List Edge)
    (start : m[dest]? = present acc) :
    (appendEdge m edge)[dest]? = present (acc ++ select dest [edge]) := by
  cases target : edge.dest with
  | none => simp [appendEdge, select, target, start]
  | some pos =>
    by_cases eq : pos = dest
    · subst pos
      cases acc <;> simp [appendEdge, select, target, start, present]
    · simp [appendEdge, select, target, Std.HashMap.getElem?_alter, eq, start]

theorem appendRow_get (m : Rows) (edges : List Edge) (dest : String) (acc : List Edge)
    (start : m[dest]? = present acc) :
    (edges.foldl appendEdge m)[dest]? = present (acc ++ select dest edges) := by
  induction edges generalizing m acc with
  | nil => simpa [select] using start
  | cons edge edges ih =>
    rw [List.foldl_cons, ih _ _ (appendEdge_get m edge dest acc start)]
    cases hit : (edge.dest == some dest) <;> simp [select, hit]

end Vnpm.Graph.Incoming
