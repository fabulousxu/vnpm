import Vnpm.Install.Isolated.Plan
import Vnpm.Proofs.BinLinks

namespace Vnpm.Install.Isolated

open Graph

theorem first_descriptor (items : List Item) (e : Item) :
    (firstAtPath (e :: items))[e.path]? = some e := by
  simp [firstAtPath]

theorem different_path (items : List Item) (e : Item) (path : String) (other : e.path ≠ path) :
    (firstAtPath (e :: items))[path]? = (firstAtPath items)[path]? := by
  simp [firstAtPath, Std.HashMap.getElem?_insert, other]

theorem resolutionChanged_iff (old new : Item) :
    resolutionChanged old new = true ↔
      old.target.isSome = true ∧ new.target.isSome = true ∧ old.resolved ≠ new.resolved := by
  simp [resolutionChanged, and_assoc]

theorem permitted (key name path : String) (ok : location key name = some path) :
    path = Location.dependency ("node_modules/.store/" ++ key) name ∧
    BinLinks.safe key = true ∧ BinLinks.safe name = true ∧ Package.Name.validOld name = true := by
  simp [location,slotName,keyShape,base] at ok
  grind

theorem key_component (key name path part : String) (ok : location key name = some path)
    (mem : part ∈ key.splitOn "/" ∨ part ∈ name.splitOn "/") :
    part ≠ ".." ∧ part ≠ "" ∧ part.toLower ≠ ".git" := by
  obtain ⟨_,k,n,_⟩ := permitted key name path ok
  rcases mem with h | h
  · exact BinLinks.safe_component key part k h
  · exact BinLinks.safe_component name part n h

theorem root_omitted_dev (owner : Node) (omitted : List String) (e : Edge) (root : owner.isRoot = true)
    (dev : e.kind = .dev) (skip : "dev" ∈ omitted) : keepEdge owner omitted e = false := by
  simp [keepEdge,root,dev,skip]

theorem workspace_omitted_optional (owner : Node) (omitted : List String) (e : Edge)
    (member : owner.workspace = true) (opt : e.kind.isOptional = true) (skip : "optional" ∈ omitted) :
    keepEdge owner omitted e = false := by
  simp [keepEdge,member,opt,skip]

theorem internal_edge (owner : Node) (omitted : List String) (e : Edge) (ordinary : owner.isRoot = false)
    (dep : owner.workspace = false) : keepEdge owner omitted e = true := by
  simp [keepEdge,ordinary,dep]

theorem legacy_link_to_owner (t : Tree) (inert : Locations) (owner provider : Node)
    (different : provider.location ≠ owner.location) (active : inert.contains provider.location = false)
    (back : provider.target = owner.location) (found : t.node? owner.location = some owner) :
    legacyTarget t inert owner provider = some owner := by
  simp [legacyTarget,different,active,back,found]

theorem legacy_skip_provider (t : Tree) (inert : Locations) (owner provider : Node)
    (blocked : provider.location = owner.location ∨ inert.contains provider.location = true) :
    legacyTarget t inert owner provider = none := by
  rcases blocked with h | h <;> simp [legacyTarget,h]

theorem proxy_order (b : Branch) : b.references.map ProxyRef.loc = b.hashOrder := by
  simp [Branch.references,Branch.hashOrder,hashGroups,List.map_map,Function.comp_def]

theorem member_entries (g : View) (n : Node) (member : g.isMember n.location = true)
    (present : g.tree.node? n.location = some n) :
    entryAt g (start g n.location) =
      some ⟨keyId (package n) "undefined",suffix g n,(g.out n.location).references⟩ ∧
    entryAt g ⟨n.location,true⟩ =
      some ⟨keyId (package n) n.version,suffix g n,(g.out n.location).references⟩ := by
  simp [start,member,entryAt,present,labelFor]

theorem distinct_proxy_visits (seen : Std.HashSet ProxyRef) (loc : String) (stored : Bool) :
    (seen.insert ⟨loc,stored⟩).contains ⟨loc,!stored⟩ = seen.contains ⟨loc,!stored⟩ := by
  cases stored <;> simp [Std.HashSet.contains_insert]

/-- On any path of new visits, every successful lookup consumes one
    of the two possible references for its inventory location. -/
theorem proxy_depth_bound (g : View) (path : List ProxyRef) (unique : path.Nodup)
    (valid : ∀ ref ∈ path, (entryAt g ref).isSome = true) :
    path.length ≤ g.tree.nodes.size * 2 := by
  let both := fun loc => [ProxyRef.mk loc false, ProxyRef.mk loc true]
  have size (xs : List String) : (xs.flatMap both).length = xs.length * 2 := by
    induction xs with
    | nil => rfl
    | cons x xs ih =>
      rw [List.flatMap_cons,List.length_append,ih]
      simp [both,Nat.add_mul,Nat.add_comm]
  rw [← Std.HashMap.length_keys,← size]
  apply unique.length_le_of_subset
  rintro ⟨loc,stored⟩ mem
  have present := valid _ mem
  have inside : loc ∈ g.tree.nodes.keys := by
    rw [Std.HashMap.mem_keys,Std.HashMap.mem_iff_isSome_getElem?]
    cases h : g.tree.nodes[loc]? <;> simp [entryAt,Tree.node?,h] at present ⊢
  exact List.mem_flatMap.mpr ⟨loc,inside,by cases stored <;> simp [both]⟩

theorem optional_member_keeps_local_visit (l : Layout) (loc : String) (fuel : Nat)
    (member : l.view.isMember loc = true) : process l loc true fuel = .ok l := by
  rw [process.eq_def]
  simp [member]
  rfl

theorem no_second_visit (g : View) (loc : ProxyRef) (path : String)
    (rows : WalkRows ProxyRef) (fuel : Nat)
    (seen : rows.seen.contains loc = true) : visit g loc path rows fuel = .ok rows := by
  rw [visit,visitUsing.eq_def]
  simp [seen]
  rfl

theorem member_connection (l : Layout) (e : Item) (dst : String)
    (real : e.kind = .link) (localOwner : l.view.isMember e.owner = true)
    (target : e.target = some dst) : l.connection e = some (e.owner,dst) := by
  simp [Layout.connection,Layout.ownerPath,real,localOwner,target]
  rfl

theorem missing_connection (l : Layout) (e : Item) (absent : e.target = none) :
    l.connection e = none := by
  simp [Layout.connection,absent,Option.bind_eq_bind]

theorem actual_target (edges : Graph.Map (List String)) (t : Tree) (src : String)
    (provider : Node) (dep : provider.location ∈ Diff.outgoing t src)
    (present : t.node? provider.location = some provider) :
    provider.target ∈ destinations edges (some t) src := by
  apply List.mem_append_right
  simp only [Option.toList_some,List.flatMap_cons,List.flatMap_nil,List.append_nil]
  exact List.mem_filterMap.mpr ⟨provider.location,dep,by simp [present]⟩

theorem physical_destinations (edges : Graph.Map (List String)) (t : Option Tree)
    (src dst : String) : dst ∈ destinations edges t src ↔
      dst ∈ (edges[src]?.getD []) ∨ ∃ tree, t = some tree ∧
        ∃ loc ∈ Diff.outgoing tree src, ∃ n, tree.node? loc = some n ∧ n.target = dst := by
  cases t <;> simp [destinations,List.mem_filterMap,Option.map_eq_some_iff]

theorem scoped_member_link (l : Layout) (members : List String) (includeRoot : Bool)
    (seen : Locations) (e : Item) (link : e.kind = .link)
    (nested : e.owner.isEmpty = false) (member : l.view.isMember e.owner = true) :
    l.inScope members includeRoot seen e = true ↔ e.owner ∈ seen := by
  simp [Layout.inScope,link,nested,Layout.ownerPath,member]

theorem unfiltered (l : Layout) (actual : Option Tree) (includeRoot : Bool) :
    selection l {includeRoot} actual = .ok none := by
  simp [selection,Filter.active]
  rfl

theorem patched_key (g : View) (n : Node) (digest : ByteArray)
    (found : g.opts.patches.byLocation.contains n.location = true) :
    storageKey g n digest = identifier g n ++ "-" ++ token digest ++ "+patch" := by
  simp [storageKey,renderKey,found]

theorem seen_order (l : Layout) (key : String) (item : Item) (seen : l.rows.contains key.toLower = true) :
    (l.add key item).order = l.order := by
  simp [Layout.add,seen]

end Vnpm.Install.Isolated
