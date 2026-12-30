import Vnpm.Graph.Incoming

namespace Vnpm.Graph.Append

/-- An ordinary node entering a previously unused, non-enclosing slot. -/
structure Entry (idx : Index) where
  target : String
  node : Node
  directories : Node.DirectoryCache
  declaration : Node.Declaration
  fresh : node.location ∉ idx.nodes
  regular : node.isLink = false
  parent : node.parent = some target

variable {idx : Index} {rows : Map (List Edge)}

def Entry.key (e : Entry idx) := (slotKey e.node.name)

def Entry.add (e : Entry idx) : Index :=
  {idx with
    order := idx.order ++ [e.node.location]
    nodes := idx.nodes.insert e.node.location e.node
    slots := idx.slots.insert (e.target, e.key) e.node.location
    directories := e.directories
    declarations := idx.declarations.insert e.node.location e.declaration}

theorem live_add (s : AppendState idx rows) (e : Entry idx)
    (slot : String × String) (loc : String) (found : e.add.slots[slot]? = some loc) :
    loc ∈ e.add.nodes := by
  simp only [Entry.add, Std.HashMap.getElem?_insert] at found
  split at found
  · cases found
    exact Std.HashMap.mem_insert_self
  · exact Std.HashMap.mem_insert.mpr (.inr (s.live slot loc found))

theorem search_other (s : AppendState idx rows) (e : Entry idx) (key : String)
    (other : key ≠ e.key) (parents : List String) :
    e.add.searchSlots key parents = idx.searchSlots key parents := by
  unfold Index.searchSlots
  congr 1
  funext parent
  have ne : (e.target, e.key) ≠ (parent, key) := fun h => other (congrArg Prod.snd h.symm)
  simp only [Entry.add, Std.HashMap.getElem?_insert, beq_iff_eq, ite_eq_right ne]
  cases slot : idx.slots[(parent, key)]? with
  | none => rfl
  | some loc =>
    have distinct : e.node.location ≠ loc := fun h => e.fresh (h.symm ▸ s.live _ loc slot)
    simp [distinct]

theorem bind_other (s : AppendState idx rows) (e : Entry idx) (n : Node) (d : Dependency)
    (other : d.indexKey ≠ e.key) : e.add.bind n d = idx.bind n d := by
  unfold Index.bind Index.bindWith Index.resolve
  rw [search_other s e _ other]
  rfl

theorem declaration_of_bind (index : Index) (n : Node) (d : Dependency) :
    (index.bind n d).toDependency = d := by
  unfold Index.bind Index.bindWith
  split <;> rfl

/-- A newly available slot can only affect declarations of its own name.
    The prior edge still contains the entire original declaration. -/
def refresh (next : Index) (key : String) (n : Node) (old : List Edge) :=
  if old.any (fun edge => edge.indexKey == key) then
    old.map fun edge => if edge.indexKey == key then next.bind n edge.toDependency else edge
  else old

theorem refresh_eq (s : AppendState idx rows) (e : Entry idx) (n : Node) :
    refresh e.add e.key n (n.deps.map (idx.bind n)) = n.deps.map (e.add.bind n) := by
  unfold refresh
  split
  · rw [List.map_map]
    apply List.map_congr_left
    intro d _
    simp only [Function.comp_apply, declaration_of_bind]
    by_cases h : d.indexKey = e.key
    · simp [h]
    · simp [h, bind_other s e n d h]
  · rename_i no
    apply List.map_congr_left
    intro d mem
    have ne : d.indexKey ≠ e.key := by
      intro eq
      apply no
      exact List.any_eq_true.mpr ⟨idx.bind n d, List.mem_map_of_mem mem, by simp [declaration_of_bind, eq]⟩
    exact (bind_other s e n d ne).symm

theorem listed_add (s : AppendState idx rows) (e : Entry idx) (loc : String) :
    loc ∈ e.add.nodes ↔ loc ∈ e.add.order := by
  simp only [Entry.add, Std.HashMap.mem_insert, beq_iff_eq, List.mem_append, List.mem_singleton, s.listed]
  rw [eq_comm, or_comm]

theorem requests_old (s : AppendState idx rows) (e : Entry idx) (loc : String)
    (mem : loc ∈ idx.order) : e.add.requests loc = idx.requests loc := by
  have ne : e.node.location ≠ loc := fun h => e.fresh (h.symm ▸ (s.listed loc).mpr mem)
  simp [Entry.add, Index.requests, Std.HashMap.getElem?_insert, ne]

def requestIndex (s : AppendState idx rows) (e : Entry idx) :=
  register s.owners e.node.location (e.node.deps.map Dependency.indexKey)

theorem requestIndex_eq (s : AppendState idx rows) (e : Entry idx) (key : String) :
    (requestIndex s e)[key]?.getD [] =
      (e.add.order.filter fun loc => (e.add.requests loc).contains key).reverse := by
  have agree : (idx.order.filter fun loc => (e.add.requests loc).contains key) =
      (idx.order.filter fun loc => (idx.requests loc).contains key) := by
    apply List.filter_congr
    intro loc mem
    rw [requests_old s e loc mem]
  have own : e.add.requests e.node.location = e.node.deps.map Dependency.indexKey := by
    simp [Entry.add, Index.requests]
  rw [requestIndex, register_get, s.exactOwners]
  change _ = ((idx.order ++ [_]).filter _).reverse
  rw [List.filter_append, agree, List.filter_cons, own]
  split <;> simp

theorem registered (s : AppendState idx rows) (loc : String) (n : Node)
    (found : idx.nodes[loc]? = some n) (d : Dependency) (declared : d ∈ n.deps) :
    loc ∈ s.owners[d.indexKey]?.getD [] := by
  rw [s.exactOwners, List.mem_reverse, List.mem_filter]
  refine ⟨(s.listed loc).mp (Std.HashMap.getElem?_eq_some_iff.mp found).choose, ?_⟩
  simp only [Index.requests, found, Option.map_some, Option.getD_some, List.contains_iff_mem]
  exact List.mem_map_of_mem declared

/-- Only owners of the newly installed name can need a new row. -/
def insertRows (s : AppendState idx rows) (e : Entry idx) : Map (List Edge) :=
  let after := e.add
  let key := e.key
  let next := replaceMany rows (s.owners[key]?.getD []) fun loc =>
    idx.nodes[loc]?.map fun n => refresh after key n (rows[loc]?.getD [])
  next.insert e.node.location (e.node.deps.map (after.bind e.node))

theorem insertRows_eq (s : AppendState idx rows) (e : Entry idx) (loc : String) :
    (insertRows s e)[loc]? = e.add.nodes[loc]?.map fun n => n.deps.map (e.add.bind n) := by
  simp only [insertRows, Std.HashMap.getElem?_insert, replaceMany_get, s.bound]
  have slot : e.add.nodes[loc]? =
      if e.node.location == loc then some e.node else idx.nodes[loc]? := Std.HashMap.getElem?_insert
  rw [slot]
  split
  · rfl
  · cases found : idx.nodes[loc]? with
    | none => simp
    | some n =>
      split
      · exact congrArg some (refresh_eq s e n)
      · rename_i absent
        apply congrArg some
        apply List.map_congr_left
        intro d mem
        exact (bind_other s e n d (fun eq => absent (eq ▸ registered s loc n found d mem))).symm

theorem covered_add (s : AppendState idx rows) (e : Entry idx) (loc : String) (n : Node)
    (found : e.add.nodes[loc]? = some n) (dir : String)
    (mem : dir ∈ Node.directories (e.add.opts.root, n.path)) :
    dir ∈ s.parents.insertMany (Node.directories (idx.opts.root, e.node.path)) := by
  rw [Std.HashSet.mem_insertMany_list, List.contains_iff_mem]
  simp only [Entry.add, Std.HashMap.getElem?_insert] at found
  split at found
  · cases found
    exact .inr mem
  · exact .inl (s.covered loc n found _ mem)

theorem regular_add (s : AppendState idx rows) (e : Entry idx) (loc : String) (n : Node)
    (found : e.add.nodes[loc]? = some n) : n.isLink = false := by
  simp only [Entry.add, Std.HashMap.getElem?_insert] at found
  split at found
  · cases found
    exact e.regular
  · exact s.regular loc n found

def stateAfter (s : AppendState idx rows) (e : Entry idx) : AppendState e.add (insertRows s e) :=
  let parents := s.parents.insertMany (Node.directories (idx.opts.root, e.node.path))
  ⟨parents, requestIndex s e, listed_add s e, requestIndex_eq s e,
    covered_add s e, regular_add s e, live_add s e, insertRows_eq s e, none⟩

def extend (s : AppendState idx rows) (e : Entry idx) (prior : Map Index.Prior) : Tree :=
  let next := e.add
  let outgoing := insertRows s e
  {next with
    outgoing
    incoming := Tree.reverseEdges next outgoing
    checks := prior
    appendState := some (stateAfter s e)}

theorem extend_outgoing (s : AppendState idx rows) (e : Entry idx) (prior : Map Index.Prior)
    (loc : String) :
    (extend s e prior).outgoing[loc]? = (Tree.connect e.add).outgoing[loc]? := by
  simpa only [extend, Tree.connect, Std.HashMap.getElem?_map] using insertRows_eq s e loc

theorem extend_incoming (s : AppendState idx rows) (e : Entry idx) (prior : Map Index.Prior) :
    (extend s e prior).incoming = (Tree.connect e.add).incoming := by
  change Tree.reverseEdges e.add (extend s e prior).outgoing =
    Tree.reverseEdges e.add (Tree.connect e.add).outgoing
  simp only [Tree.reverseEdges, extend_outgoing]

open Incoming

theorem named_add (s : AppendState idx rows) (e : Entry idx) (named : Named idx) :
    Named e.add := by
  intro slot loc n placed found
  simp only [Entry.add, Std.HashMap.getElem?_insert, beq_iff_eq] at placed found
  split at placed
  · rename_i eq
    subst slot
    cases placed
    simp at found
    subst n
    rfl
  · have ne : e.node.location ≠ loc := fun h => e.fresh (h.symm ▸ s.live _ loc placed)
    exact named slot loc n placed (by simpa only [ne, ↓reduceIte] using found)

def providers (old : Stored idx rows) (e : Entry idx) :=
  register old.providers e.node.location [e.key]

theorem providers_get (old : Stored idx rows) (e : Entry idx) (key loc : String) :
    loc ∈ (providers old e)[key]?.getD [] ↔
    ∃ n, e.add.nodes[loc]? = some n ∧ (slotKey n.name) = key := by
  rw [providers, register_get]
  simp only [List.contains_iff_mem, List.mem_singleton, Entry.add, Std.HashMap.getElem?_insert, beq_iff_eq]
  by_cases same : e.node.location = loc
  · subst loc
    have absent : idx.nodes[e.node.location]? = none := Std.HashMap.getElem?_eq_none e.fresh
    split <;> simp_all [old.groups, Entry.key] <;> exact Ne.symm (by assumption)
  · split <;> simp [Ne.symm same, old.groups]

theorem select_other (s : AppendState idx rows) (old : Stored idx rows) (e : Entry idx)
    (dest : String) (other : dest ∉ (providers old e)[e.key]?.getD [])
    (src : Node) (deps : List Dependency) :
    select dest (deps.map (e.add.bind src)) = select dest (deps.map (idx.bind src)) := by
  induction deps with
  | nil => rfl
  | cons d deps ih =>
    simp only [select, List.map_cons, List.filter_cons] at ih ⊢
    rw [ih]
    by_cases same : d.indexKey = e.key
    · have next : (e.add.bind src d).dest ≠ some dest := by
        intro hit
        apply other
        apply (providers_get old e _ dest).mpr
        rw [← same]
        exact bound_name (named_add s e old.named) src d dest hit
      have prior : (idx.bind src d).dest ≠ some dest := by
        intro hit
        obtain ⟨n, found, name⟩ := bound_name old.named src d dest hit
        have ne : e.node.location ≠ dest := fun h =>
          e.fresh (h.symm ▸ (Std.HashMap.getElem?_eq_some_iff.mp found).choose)
        apply other
        exact (providers_get old e _ dest).mpr
          ⟨n, by simp [Entry.add, Std.HashMap.getElem?_insert, ne, found], name.trans same⟩
      simp only [beq_iff_eq, next, prior, ↓reduceIte]
    · rw [bind_other s e src d same]

theorem collect_other (s : AppendState idx rows) (old : Stored idx rows) (e : Entry idx)
    {fresh : Rows} (ready : AppendState e.add fresh)
    (dest : String) (other : dest ∉ (providers old e)[e.key]?.getD []) :
    collect idx.order fresh dest = collect idx.order rows dest := by
  apply congrArg List.flatten
  apply List.map_congr_left
  intro loc mem
  have ne : e.node.location ≠ loc := fun h => e.fresh (h.symm ▸ (s.listed loc).mpr mem)
  have same : e.add.nodes[loc]? = idx.nodes[loc]? := by
    simp [Entry.add, Std.HashMap.getElem?_insert, ne]
  rw [ready.bound, s.bound, same]
  cases idx.nodes[loc]? with
  | none => rfl
  | some n => exact select_other s old e dest other n n.deps

/-- All providers of the newly available name can gain or lose edges due
    to shadowing. Other providers can only gain edges from the last row. -/
def updateInverse (s : AppendState idx rows) (old : Stored idx rows) (e : Entry idx)
    {fresh : Rows} (ready : AppendState e.add fresh) : Stored e.add fresh :=
  let byName := providers old e
  let touched := byName[e.key]?.getD []
  let sources := (ready.owners[e.key]?.getD []).reverse
  let extra := fresh[e.node.location]?.getD []
  let initial := extra.foldl appendEdge old.entries
  let entries := replaceMany initial touched (fun loc => present (collect sources fresh loc))
  { entries
    providers := byName
    named := named_add s e old.named
    groups := providers_get old e
    inverse := by
      intro dest
      unfold entries
      rw [replaceMany_get]
      split
      · rename_i mem
        obtain ⟨n, found, key⟩ := (providers_get old e _ dest).mp mem
        apply congrArg present
        simpa only [key, sources] using collect_owners ready (named_add s e old.named) dest n found
      · rename_i other
        change (extra.foldl appendEdge old.entries)[dest]? =
          present (collect (idx.order ++ [e.node.location]) fresh dest)
        rw [appendRow_get _ _ _ _ (old.inverse dest)]
        rw [← collect_other s old e ready dest other]
        simp [collect, extra] }

def fastExtend (s : AppendState idx rows) (e : Entry idx) (prior : Map Index.Prior) : Tree :=
  match s.back with
  | none => extend s e prior
  | some old =>
    let outgoing := insertRows s e
    let ready := stateAfter s e
    let back := updateInverse s old e ready
    {e.add with
      outgoing
      incoming := back.entries
      checks := prior
      appendState := some {ready with back := some back}}

theorem fastExtend_index (s : AppendState idx rows) (e : Entry idx) (prior : Map Index.Prior) :
    (fastExtend s e prior).toIndex = e.add := by
  unfold fastExtend
  split <;> rfl

theorem fastExtend_outgoing (s : AppendState idx rows) (e : Entry idx) (prior : Map Index.Prior)
    (loc : String) :
    (fastExtend s e prior).outgoing[loc]? = (Tree.connect e.add).outgoing[loc]? := by
  unfold fastExtend
  split <;> exact extend_outgoing s e prior loc

/-- Equality covers absent entries and the order and multiplicity of
    every incoming edge. Hash table capacity is unobservable here. -/
theorem fastExtend_incoming (s : AppendState idx rows) (e : Entry idx) (prior : Map Index.Prior)
    (dest : String) :
    (fastExtend s e prior).incoming[dest]? = (Tree.connect e.add).incoming[dest]? := by
  unfold fastExtend
  rw [← extend_incoming s e prior]
  split
  · rfl
  · rename_i old _
    exact ((updateInverse s old e (stateAfter s e)).inverse dest).trans
      (reverseEdges_get _ _ _).symm

private theorem same_filterMap {α β : Type} {f g : α → Option β} {xs : List α}
    (h : ∀ x ∈ xs, f x = g x) : xs.filterMap f = xs.filterMap g := by
  induction xs with
  | nil => rfl
  | cons x xs ih =>
    rw [List.filterMap_cons, List.filterMap_cons, h x (by simp), ih (fun y mem => h y (by simp [mem]))]

/-- All old nodes keep their lexical ancestors. This also covers an
    inventory that has unrelated directories outside node_modules. -/
theorem placement_unchanged (s : AppendState idx rows) (e : Entry idx)
    (separate : e.node.location ∉ s.parents) (loc : String) (n : Node)
    (found : idx.nodes[loc]? = some n) :
    n.place idx.opts e.add.nodes = n.place idx.opts idx.nodes := by
  unfold Node.place
  split
  · rfl
  congr 1
  apply same_filterMap
  intro path mem
  have dir : Config.Path.relative idx.opts.root path ∈ s.parents := by
    apply s.covered loc n found
    exact List.mem_map_of_mem mem
  have ne : e.node.location ≠ Config.Path.relative idx.opts.root path := fun h => separate (h.symm ▸ dir)
  simp [Node.nonLink?, Entry.add, Std.HashMap.getElem?_insert, ne]

/-- Prepare evidence once after a full placement. A new root, a changed
    manifest or edited outgoing edges require a new index. -/
def prepare (index : Index) (previous : Map Index.Prior) (out : Map (List Edge)) : Tree :=
  let base := Tree.reconnect index previous out
  if index.opts.global || !index.opts.workspaces.isEmpty || !index.lock.isEmpty ||
      index.order.length != index.nodes.size ||
      !index.nodes[""]?.any (fun root => !OverrideSet.hasKeys (root.pkg.get "overrides")) then base
  else if valid : listed index ∧ index.slots.all (fun _ loc => index.nodes.contains loc) ∧
      index.nodes.all (fun _ n => !n.isLink) then
    let parents := Std.HashSet.ofList (index.nodes.toList.flatMap fun kv =>
      Node.directories (index.opts.root, kv.2.path))
    let ready : AppendState index base.outgoing := {
      parents
      owners := track index index.order {}
      back := Incoming.capture index base.outgoing base.incoming rfl
      listed := (listed_iff index).mp valid.1
      exactOwners := fun key => by simp [track_get]
      covered := by
        intro loc n found dir present
        rw [Std.HashSet.mem_ofList, List.contains_iff_mem]
        exact List.mem_flatMap.mpr ⟨(loc,n), Std.HashMap.mem_toList_iff_getElem?_eq_some.mpr found, present⟩
      regular := by
        intro loc n found
        obtain ⟨mem, rfl⟩ := Std.HashMap.getElem?_eq_some_iff.mp found
        simpa using Std.HashMap.all_eq_true_iff_forall_mem_getElem.mp valid.2.2 loc mem
      live := by
        intro slot loc found
        obtain ⟨mem, rfl⟩ := Std.HashMap.getElem?_eq_some_iff.mp found
        exact Std.HashMap.mem_iff_contains.mpr
          (Std.HashMap.all_eq_true_iff_forall_mem_getElem.mp valid.2.1 slot mem)
      bound := by
        intro loc
        simpa only [base, Tree.connect, Std.HashMap.getElem?_map] using
          Tree.reconnect_outgoing index previous out loc }
    {base with appendState := some ready}
  else base

/-- Unsupported shapes and invalid declarations fall back to the full
    constructor, preserving its error ordering and override processing. -/
def entry? (s : AppendState idx rows) (target : String) (fresh : Node) :
    Option {e : Entry idx // e.node.location ∉ s.parents ∧ e.node.location = fresh.location} := do
  guard (!fresh.isRoot && !fresh.isLink && !idx.slots.contains (target, (slotKey fresh.name)))
  let raw := idx.nodes.insert fresh.location fresh
  let (placed, dirs) := fresh.placeCached idx.opts raw idx.directories idx.directories
  let (.ok n, some saved) := placed.declareCached idx.opts none | none
  let child := {n with workspace := false, linkVersion := none}
  if valid : child.location ∉ idx.nodes ∧ child.isLink = false ∧ child.parent = some target ∧
      child.location ∉ s.parents ∧ child.location = fresh.location then
    some ⟨⟨target, child, dirs, saved, valid.1, valid.2.1, valid.2.2.1⟩, valid.2.2.2⟩
  else none

def tryInsert? (t : Tree) (target : String) (fresh : Node) (legacy : Bool) :
    Option (Tree × Node) := do
  let state ← t.appendState
  guard (!legacy || t.opts.legacyPeerDeps)
  let next ← entry? state target fresh
  return (fastExtend state next.val t.checks, next.val.node)

theorem entry_preserves_placement (s : AppendState idx rows) (fresh : Node)
    (added : {e : Entry idx // e.node.location ∉ s.parents ∧ e.node.location = fresh.location})
    (loc : String) (n : Node)
    (found : idx.nodes[loc]? = some n) :
    n.place idx.opts (idx.nodes.insert fresh.location added.val.node) = n.place idx.opts idx.nodes := by
  have same := placement_unchanged s added.val added.property.1 loc n found
  simp only [Entry.add, added.property.2] at same
  exact same

theorem inserted_edges (t : Tree) (target : String) (fresh : Node) (legacy : Bool)
    (tree : Tree) (n : Node) (added : tryInsert? t target fresh legacy = some (tree, n)) (loc : String) :
    tree.outgoing[loc]? = (Tree.connect tree.toIndex).outgoing[loc]? ∧
    tree.incoming[loc]? = (Tree.connect tree.toIndex).incoming[loc]? := by
  obtain ⟨state, _, rest⟩ := Option.bind_eq_some_iff.mp added
  obtain ⟨_, _, rest⟩ := Option.bind_eq_some_iff.mp rest
  obtain ⟨next, _, out⟩ := Option.bind_eq_some_iff.mp rest
  change some (_, _) = some (tree, n) at out
  obtain ⟨rfl, rfl⟩ := Prod.mk.inj (Option.some.inj out)
  rw [fastExtend_index]
  exact ⟨fastExtend_outgoing _ _ _ loc, fastExtend_incoming _ _ _ loc⟩

theorem inserted_node (t : Tree) (target : String) (fresh : Node) (legacy : Bool) (tree : Tree) (n : Node)
    (added : tryInsert? t target fresh legacy = some (tree, n)) :
    tree.node? fresh.location = some n ∧ n.location = fresh.location ∧
    fresh.location ∉ t.nodes ∧ n.isLink = false := by
  obtain ⟨state, _, rest⟩ := Option.bind_eq_some_iff.mp added
  obtain ⟨_, _, rest⟩ := Option.bind_eq_some_iff.mp rest
  obtain ⟨next, _, out⟩ := Option.bind_eq_some_iff.mp rest
  change some (_, _) = some (tree, n) at out
  obtain ⟨rfl, rfl⟩ := Prod.mk.inj (Option.some.inj out)
  obtain ⟨e, _, eq⟩ := next
  dsimp only
  exact ⟨by rw [Tree.node?, fastExtend_index, ← eq]; exact Std.HashMap.getElem?_insert_self,
    eq, eq ▸ e.fresh, e.regular⟩

end Vnpm.Graph.Append
