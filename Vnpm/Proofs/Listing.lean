import Vnpm.Commands.List
import Vnpm.Proofs.NameOrder

namespace Vnpm.Graph.Listing

/-- Adding the production filter drops exactly the production edges at
    an effective depth of zero. This includes workspace traversal roots. -/
theorem omit_prod (opts : Options) (depth : Nat) (e : Edge) (dest : Option Node) :
    ({opts with omitted := opts.omitted ++ ["prod"]}).includes depth e dest =
      (opts.includes depth e dest && !(depth == 0 && e.kind == .prod)) := by
  by_cases root : depth = 0 <;> by_cases prod : e.kind = .prod <;>
    simp [Options.includes, root, prod]

theorem expand_requires_original (item : Item) (opts : Options) (n : Node) (depth : Nat)
    (h : item.expand? opts = some (n, depth)) :
    item.node = some n ∧ item.deduped = false ∧ opts.expands depth = true ∧
    depth = (if n.workspace then 0 else item.depth) := by
  cases he : item.node with
  | none => simp [Item.expand?, he] at h
  | some node =>
    cases hd : item.deduped
    · cases hv : opts.expands (if node.workspace then 0 else item.depth) <;>
        simp [Item.expand?, he, hd, hv] at h
      obtain ⟨rfl, rfl⟩ := h
      simp [hv]
    · simp [Item.expand?, he, hd] at h

theorem no_duplicate_expansion (item : Item) (opts : Options) (h : item.deduped = true) :
    item.expand? opts = none := by
  cases he : item.node <;> simp [Item.expand?, he, h]

theorem optional_absence (t : Tree) (e : Edge) (h : e.kind.isOptional = true) :
    (missing t e).problems = [] := by
  simp [missing, Item.problems, h]

theorem required_absence (t : Tree) (e : Edge) (h : e.kind.isOptional = false) :
    (missing t e).problems ≠ [] := by
  simp [missing, Item.problems, h]

theorem explicit_depth (opts : Options) (bound : Int) (depth : Nat) (h : opts.depth = some bound) :
    opts.expands depth = true ↔ (depth : Int) ≤ bound := by
  simp [Options.expands, h]

theorem skip_over_depth (item : Item) (opts : Options) (n : Node) (bound : Int)
    (h : opts.depth = some bound) (hn : item.node = some n) (hw : n.workspace = false)
    (hd : bound < (item.depth : Int)) : item.expand? opts = none := by
  cases he : item.expand? opts with
  | none => rfl
  | some result =>
    obtain ⟨child, depth⟩ := result
    obtain ⟨found, _, ok, eq⟩ := expand_requires_original item opts child depth he
    rw [hn] at found
    cases found
    simp [hw] at eq
    have := (explicit_depth opts bound depth h).mp ok
    omega

open Archive.PackageOrder (Rank indices? decode reorder)

theorem present_in_inputs {tree : Tree} {n : Node} (h : n ∈ tree.all) :
    (present tree n).pkgid ∈ orderInputs tree :=
  List.mem_flatMap.mpr ⟨n,h,List.mem_cons_self⟩

theorem missing_in_inputs {tree : Tree} {n : Node} {e : Edge}
    (h : n ∈ tree.all) (edge : e ∈ tree.edgesOut n.target)
    (absent : e.dest.bind tree.node? = none) : (missing tree e).pkgid ∈ orderInputs tree := by
  apply List.mem_flatMap.mpr
  refine ⟨n,h,List.mem_cons_of_mem _ (List.mem_filterMap.mpr ⟨e,edge,?_⟩)⟩
  simp [absent]

theorem map_checked {α β : Type} {f : α → Option β} {xs : List α} {ys : List β}
    (h : xs.mapM f = some ys) :
    xs.length = ys.length ∧ ∀ x ∈ xs, ∃ y ∈ ys, f x = some y :=
  NameOrder.map_checked h

theorem table_valid {names : List String} {reply : Json} {table : Map Rank}
    (h : rankTable names reply = some table) :
    (∀ name, name ∈ table ↔ name ∈ names) ∧
    ∃ rows, reply = .arr rows ∧ rows.length = names.length ∧
      ∀ row ∈ rows, ∃ rank < names.length, indices? row = some [0,0,rank] :=
  NameOrder.table_valid h

theorem incomplete_rankings {table : Map Rank} {items : List Item} {item : Item}
    (mem : item ∈ items) (absent : item.pkgid ∉ table) :
    childrenInOrder (some table) items = none := by
  unfold childrenInOrder
  have deny : items.mapM (fun child => table[child.pkgid]?) = none := by
    cases h : items.mapM (fun child => table[child.pkgid]?) with
    | none => rfl
    | some ranks =>
      obtain ⟨_,_,found⟩ := (map_checked h).2 item mem
      rw [Std.HashMap.getElem?_eq_none absent] at found
      contradiction
  simp [deny]

theorem child_order_perm (priority : Option (Map Rank)) (items result : List Item)
    (h : childrenInOrder priority items = some result) : result.Perm items := by
  cases priority with
  | none =>
    obtain rfl := Option.some.inj h
    unfold Collate.sortBy
    simpa [Function.comp_def] using
      (List.mergeSort_perm (items.map fun item => (Collate.key item.pkgid,item))
        (fun a b => Collate.le a.1 b.1)).map Prod.snd
  | some table =>
    obtain ⟨_,_,ordered⟩ := Option.bind_eq_some_iff.mp h
    exact Archive.PackageOrder.reorder_perm _ _ _ ordered

end Vnpm.Graph.Listing
