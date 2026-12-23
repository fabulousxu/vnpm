import Vnpm.Graph.Tree
import Vnpm.Proofs.Location

namespace Vnpm.Graph

/-- The cache stores no information about which slots exist or are links.
    In particular this equality needs no invariant about the previous tree. -/
theorem Node.placeCached_eq (n : Node) (opts : Options) (nodes : Map Node)
    (previous fresh : DirectoryCache) :
    (n.placeCached opts nodes previous fresh).1 = n.place opts nodes := by
  unfold placeCached place
  split
  · rfl
  · let key := (opts.root, n.path)
    let dirs : {l : List String // l = directories key} :=
      match previous.get? key with
      | some hit => hit
      | none => ⟨directories key, rfl⟩
    change n.withAncestors opts (dirs.val.filterMap (nonLink? nodes)) = _
    rw [dirs.property, directories, List.filterMap_map]
    rfl

theorem Node.withDeclarations_eq (n : Node) (deps : List Dependency) :
    n.withDeclarations deps = {n with deps} := by
  unfold withDeclarations
  split
  · rename_i h
    rw [← h]
  · rfl

theorem Node.placeCached_declares (n : Node) (opts : Options) (nodes : Map Node)
    (previous fresh : DirectoryCache) :
    (n.placeCached opts nodes previous fresh).1.declare opts =
      (n.place opts nodes).declare opts := by
  rw [placeCached_eq]

theorem Node.placeCached_records (n : Node) (opts : Options) (nodes : Map Node)
    (previous fresh : DirectoryCache) (nonroot : n.isRoot = false) :
    ((n.placeCached opts nodes previous fresh).2.get? (opts.root,n.path)).isSome = true := by
  simp [placeCached, nonroot, Std.DHashMap.get?_insert_self]

theorem Validation.recall_eq (q : Input) (old : Option Saved) :
    (Validation.recall q old).result = q.run := by
  cases old with
  | none => rfl
  | some hit =>
    by_cases h : hit.input = q
    · simpa [Validation.recall, h] using hit.correct
    · simp [Validation.recall, h]

theorem Dependency.checkCached_eq (d : Dependency) (old : Option Validation.Saved)
    (o : Origin) (c : Candidate) : (d.checkCached old o c).1 = d.validate o c := by
  obtain ⟨⟨base, home⟩, links, resolved, lock⟩ := o
  cases lock <;> first | rfl | exact Validation.recall_eq _ _

theorem Dependency.checkCached_locked (d : Dependency) (old : Option Validation.Saved)
    (o : Origin) (c : Candidate) (locked : o.locked ≠ .null) :
    d.checkCached old o c = (d.validate o c, none) := by
  unfold checkCached
  split
  · contradiction
  · rfl

theorem Index.cached_bind (idx : Index) (src : Node) (d : Dependency)
    (old : Option Validation.Saved) :
    (idx.bindWith src d (d.checkCached old)).1 = idx.bind src d := by
  cases h : idx.resolve src d with
  | none => simp [bind, bindWith, h]
  | some pair =>
    obtain ⟨loc, child⟩ := pair
    simp only [bind, bindWith, h, Dependency.checkCached_eq]

theorem Edge.share_eq (e : Edge) (previous : Option Edge) :
    e.share previous = e := by
  cases previous with
  | none => rfl
  | some old =>
    by_cases eq : old = e <;> simp [share, eq]

theorem Index.row_eq (idx : Index) (src : Node) (prior : Prior) (edges : Array Edge) :
    (idx.row src prior edges).map Prod.fst = src.deps.map (idx.bind src) := by
  suffices ∀ (deps : List Dependency) (f : Nat → Option Validation.Saved) (g : Nat → Option Edge),
      (deps.mapIdx fun i d =>
        let item := idx.bindWith src d (d.checkCached (f i))
        (item.1.share (g i), item.2)).map Prod.fst = deps.map (idx.bind src) from
    this src.deps (fun i => prior[i]?.join) (fun i => edges[i]?)
  intro deps
  induction deps with
  | nil => intro f g; rfl
  | cons d ds ih =>
    intro f g
    rw [List.mapIdx_cons, List.map_cons, List.map_cons]
    congr 1
    · simp only [Edge.share_eq, cached_bind]
    · exact ih (fun i => f (i + 1)) (fun i => g (i + 1))

theorem Tree.reconnect_outgoing (idx : Index) (previous : Map Index.Prior)
    (edges : Map (List Edge)) (loc : String) :
    (reconnect idx previous edges).outgoing[loc]? = (connect idx).outgoing[loc]? := by
  cases h : idx.nodes[loc]? <;> simp [reconnect, connect, Std.HashMap.getElem?_map, h, Index.row_eq]

theorem Tree.reconnect_incoming (idx : Index) (previous : Map Index.Prior) (edges : Map (List Edge)) :
    (reconnect idx previous edges).incoming = (connect idx).incoming := by
  change reverseEdges idx (reconnect idx previous edges).outgoing =
    reverseEdges idx (connect idx).outgoing
  simp only [reverseEdges, reconnect_outgoing]

theorem Index.bind_exists (idx : Index) (src : Node) (d : Dependency) (loc : String)
    (h : (idx.bind src d).dest = some loc) : ∃ child, idx.nodes[loc]? = some child := by
  unfold bind bindWith at h
  cases he : idx.resolve src d with
  | none => simp [he] at h
  | some pair =>
    obtain ⟨pos, child⟩ := pair
    simp [he] at h
    subst pos
    exact ⟨child, (Location.first_sound he).1⟩

theorem Index.unresolved_iff (idx : Index) (src : Node) (d : Dependency) :
    (idx.bind src d).dest = none ↔
      ∀ pos ∈ idx.candidates src d, idx.nodes[pos]? = none := by
  rw [← Location.first_none (lookup := fun pos => idx.nodes[pos]?)]
  change _ ↔ idx.resolve src d = none
  cases he : idx.resolve src d <;> simp [bind, bindWith, he]

theorem Tree.outgoing_at (idx : Index) (loc : String) (n : Node) (h : idx.nodes[loc]? = some n) :
    (connect idx).edgesOut loc = n.deps.map (idx.bind n) := by
  simp [edgesOut, connect, Std.HashMap.getElem?_map, h]

theorem Tree.edge_exists (idx : Index) (loc : String) (n : Node) (h : idx.nodes[loc]? = some n)
    (d : Dependency) (hd : d ∈ n.deps) :
    ∃ e ∈ (connect idx).edgesOut loc, e.toDependency = d := by
  rw [outgoing_at idx loc n h]
  refine ⟨idx.bind n d, List.mem_map_of_mem hd, ?_⟩
  unfold Index.bind Index.bindWith
  split <;> rfl

theorem Tree.resolved_exists (idx : Index) (loc target : String) (e : Edge)
    (he : e ∈ (connect idx).edgesOut loc) (ht : e.dest = some target) :
    ∃ n, (connect idx).node? target = some n := by
  cases h : idx.nodes[loc]? with
  | none => simp [edgesOut, connect, Std.HashMap.getElem?_map, h] at he
  | some n =>
    rw [outgoing_at idx loc n h] at he
    obtain ⟨d, _, rfl⟩ := List.mem_map.mp he
    exact idx.bind_exists n d target ht

end Vnpm.Graph
