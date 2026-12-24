import Vnpm.Graph.Tree
import Vnpm.Proofs.Location

namespace Vnpm.Graph

namespace Index

theorem no_prior (removed : Map Nat) (nodes : Map Node) (parent : String) (pos : Nat) :
    retire removed nodes parent none pos = removed := rfl

theorem late_parent (removed : Map Nat) (nodes : Map Node) (parent : String)
    (prior : Option String) (pos : Nat) (late : parent ∉ nodes) :
    retire removed nodes parent prior pos = removed := by
  cases prior <;> simp [retire,Std.HashMap.contains_iff_mem,late]

theorem retired_at (removed : Map Nat) (nodes : Map Node) (parent old : String)
    (pos : Nat) (here : parent ∈ nodes) :
    (retire removed nodes parent (some old) pos)[old]? = some pos := by
  simp [retire,Std.HashMap.contains_iff_mem,here]

theorem retained_iff (removed : Map Nat) (i : Nat) (loc : String) :
    retained removed i loc ↔ ∀ dir ∈ Location.directories loc, ∀ cutoff,
      removed[dir]? = some cutoff → cutoff ≤ i := by
  simp only [retained,List.all_eq_true,decide_eq_true_eq]
  constructor
  · intro valid dir found cutoff read
    simpa [read] using valid dir found
  · intro valid dir found
    cases h : removed[dir]? with
    | none => exact Nat.zero_le _
    | some cutoff => exact valid dir found cutoff h

theorem earlier_rejected (removed : Map Nat) (nodes : Map Node) (parent old loc : String)
    (i pos : Nat) (here : parent ∈ nodes) (under : old ∈ Location.directories loc) (lt : i < pos) :
    retained (retire removed nodes parent (some old) pos) i loc = false := by
  apply Bool.eq_false_iff.mpr
  intro keep
  exact Nat.not_le_of_lt lt ((retained_iff ..).mp keep old under pos (retired_at _ _ _ _ _ here))

theorem keep_later (removed : Map Nat) (nodes : Map Node) (parent old loc : String)
    (i pos : Nat) (keep : retained removed i loc) (safe : pos ≤ i ∨ old ∉ Location.directories loc) :
    retained (retire removed nodes parent (some old) pos) i loc := by
  apply (retained_iff ..).mpr
  intro dir under cutoff read
  have valid := (retained_iff ..).mp keep dir under cutoff
  simp only [retire] at read
  split at read
  · rw [Std.HashMap.getElem?_insert] at read
    split at read
    · rename_i eq
      rw [← Option.some.inj read]
      exact safe.resolve_right (fun absent => absent (by rwa [beq_iff_eq.mp eq]))
    · exact valid read
  · exact valid read

theorem survivors_iff (removed : Map Nat) (records : List Node) (n : Node) :
    n ∈ survivors removed records ↔
      ∃ i, records[i]? = some n ∧ retained removed i n.location := by
  constructor
  · intro h
    obtain ⟨⟨n',i⟩,mem,eq⟩ := List.mem_map.mp h
    change n' = n at eq
    subst n'
    obtain ⟨atIndex,keep⟩ := List.mem_filter.mp mem
    exact ⟨i,List.mem_zipIdx_iff_getElem?.mp atIndex,keep⟩
  · rintro ⟨i,atIndex,keep⟩
    exact List.mem_map.mpr ⟨(n,i),List.mem_filter.mpr
      ⟨List.mem_zipIdx_iff_getElem?.mpr atIndex,keep⟩,rfl⟩

theorem survivors_sublist (removed : Map Nat) (records : List Node) :
    (survivors removed records).Sublist records := by
  unfold survivors
  conv => rhs; rw [← List.zipIdx_map_fst 0 records]
  exact List.filter_sublist.map Prod.fst

end Index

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

theorem Node.Declaration.read_input (pkg : Json) (scope : Scope) (previous : Option Declaration) :
    (read pkg scope previous).pkg = pkg ∧ (read pkg scope previous).scope = scope := by
  cases previous with
  | none => exact ⟨rfl, rfl⟩
  | some old =>
    simp only [read]
    split
    · assumption
    · exact ⟨rfl, rfl⟩

theorem Node.Declaration.read_result (pkg : Json) (scope : Scope) (previous : Option Declaration) :
    (read pkg scope previous).result = Dependency.collect pkg scope := by
  obtain ⟨p, s⟩ := read_input pkg scope previous
  rw [(read pkg scope previous).correct, p, s]

theorem Node.declareCached_eq (n : Node) (opts : Options) (previous : Option Declaration) :
    (n.declareCached opts previous).1 = n.declare opts := by
  cases h : n.isLink <;> simp [declareCached, declare, h, Declaration.read_result]

theorem Node.declareCached_link (n : Node) (opts : Options) (previous : Option Declaration)
    (link : n.isLink = true) :
    n.declareCached opts previous = (.ok {n with deps := []}, none) := by
  simp [declareCached, declare, link]

theorem Node.declareCached_error (n : Node) (opts : Options) (previous : Option Declaration)
    (regular : n.isLink = false) (msg : String) :
    (n.declareCached opts previous).1 = .error ⟨"", msg⟩ ↔
      Dependency.collect n.pkg (n.scope opts) = .error msg := by
  rw [declareCached_eq]
  cases h : Dependency.collect n.pkg (n.scope opts) <;> simp [declare, declared, regular, h]

theorem Node.place_declare_cached (n : Node) (opts : Options) (nodes : Map Node)
    (previous fresh : DirectoryCache) (prior : Map Declaration) :
    (let placed := (n.placeCached opts nodes previous fresh).1
     (placed.declareCached opts prior[placed.location]?).1) = (n.place opts nodes).declare opts := by
  simp only [declareCached_eq, placeCached_eq]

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

theorem Index.resolve_by_name (idx : Index) (src : Node) (d : Dependency) :
    idx.resolve src d = idx.searchSlots (slotKey d.name) src.search := by
  rw [Index.resolve,Dependency.indexKey_eq]

theorem Index.bind_slot (idx : Index) (src : Node) (d : Dependency) :
    (idx.bind src d).indexKey = (slotKey d.name) := by
  unfold Index.bind Index.bindWith
  split <;> exact d.indexKey_eq

theorem Index.row_slots (idx : Index) (src : Node) (prior : Prior) (edges : Array Edge) :
    ((idx.row src prior edges).map Prod.fst).map (fun e => e.indexKey) =
      src.deps.map (fun d => (slotKey d.name)) := by
  rw [Index.row_eq, List.map_map]
  apply List.map_congr_left
  exact fun d _ => bind_slot idx src d

theorem Index.bind_cached_name (idx : Index) (src : Node) (d : Dependency) :
    (idx.bind src d).key = d.name.toLower := by
  unfold Index.bind Index.bindWith
  split <;> exact d.key_eq

theorem Index.row_cached_names (idx : Index) (src : Node) (prior : Prior) (edges : Array Edge) :
    ((idx.row src prior edges).map Prod.fst).map (fun e => e.key) =
      src.deps.map (fun d => d.name.toLower) := by
  rw [Index.row_eq, List.map_map]
  apply List.map_congr_left
  exact fun d _ => bind_cached_name idx src d

theorem Tree.reconnect_outgoing (idx : Index) (previous : Map Index.Prior)
    (edges : Map (List Edge)) (loc : String) :
    (reconnect idx previous edges).outgoing[loc]? = (connect idx).outgoing[loc]? := by
  cases h : idx.nodes[loc]? <;> simp [reconnect, connect, Std.HashMap.getElem?_map, h, Index.row_eq]

theorem Tree.reconnect_incoming (idx : Index) (previous : Map Index.Prior) (edges : Map (List Edge)) :
    (reconnect idx previous edges).incoming = (connect idx).incoming := by
  change reverseEdges idx (reconnect idx previous edges).outgoing =
    reverseEdges idx (connect idx).outgoing
  simp only [reverseEdges, reconnect_outgoing]

theorem Index.searchSlots_first (idx : Index) (key : String) (parents : List String) :
    idx.searchSlots key parents = Location.first? (fun loc => idx.nodes[loc]?)
      (parents.filterMap fun parent => idx.slots[(parent, key)]?) := by
  induction parents with
  | nil => rfl
  | cons p ps ih =>
    simp only [searchSlots, List.findSome?_cons, List.filterMap_cons] at *
    cases h : idx.slots[(p, key)]? with
    | none => simpa [h] using ih
    | some loc =>
      cases found : idx.nodes[loc]? <;> simp [found, Location.first?]
      exact ih

theorem Index.resolve_first (idx : Index) (src : Node) (d : Dependency) :
    idx.resolve src d = Location.first? (fun loc => idx.nodes[loc]?) (idx.candidates src d) :=
  idx.searchSlots_first d.indexKey src.search

theorem Index.resolve_iff (idx : Index) (src : Node) (d : Dependency) (loc : String) (child : Node) :
    idx.resolve src d = some (loc, child) ↔
      idx.nodes[loc]? = some child ∧ ∃ before after,
        idx.candidates src d = before ++ loc :: after ∧ ∀ pos ∈ before, idx.nodes[pos]? = none := by
  rw [resolve_first]
  constructor
  · exact Location.first_sound
  · rintro ⟨found, before, after, order, absent⟩
    rw [order]
    exact Location.first_complete before after found absent

theorem Index.bind_exists (idx : Index) (src : Node) (d : Dependency) (loc : String)
    (h : (idx.bind src d).dest = some loc) : ∃ child, idx.nodes[loc]? = some child := by
  unfold bind bindWith at h
  cases he : idx.resolve src d with
  | none => simp [he] at h
  | some pair =>
    obtain ⟨pos, child⟩ := pair
    simp [he] at h
    subst pos
    exact ⟨child, ((idx.resolve_iff src d loc child).mp he).1⟩

theorem Index.unresolved_iff (idx : Index) (src : Node) (d : Dependency) :
    (idx.bind src d).dest = none ↔
      ∀ pos ∈ idx.candidates src d, idx.nodes[pos]? = none := by
  rw [← Location.first_none (lookup := fun pos => idx.nodes[pos]?)]
  rw [← resolve_first]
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
