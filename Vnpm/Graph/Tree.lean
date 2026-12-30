import Vnpm.Data.JsonEq
import Vnpm.Graph.Validity
import Vnpm.Graph.OverrideSet
import Vnpm.Graph.Extension
import Vnpm.Graph.Location
import Vnpm.Config.Workspaces
import Vnpm.Lockfile.Load
import Std.Data.HashMap

namespace Vnpm.Graph

open Config

abbrev Map (α : Type) := Std.HashMap String α
abbrev Error := Lockfile.Error

structure Options where
  root : String
  home : String
  installLinks : Bool := false
  legacyPeerDeps : Bool := false
  global : Bool := false
  workspaces : List (String × String) := []
  workspaceOrder : WorkspaceOrder := .priority
  extension : Extension.Settings := {}
  extensionHost : Option Extension.Host := none
  linked : Bool := false
  /-- Reconsider a public lock whose project edges point to another
      registry package. Ordinary dep-valid and peers retain npm semantics. -/
  repairRegistrySlots : Bool := false
  deriving Repr

def Options.withWorkspaceMap (opts : Options) (items : List (String × String)) : Options :=
  {opts with workspaces := items, workspaceOrder := .insertion}

structure Node where
  location : String
  name : String
  path : String
  realpath : String
  pkg : Json
  link : Option String := none
  linkVersion : Option String := none
  resolved : String := ""
  integrity : String := ""
  /-- Resolver provenance, never read from package.json. -/
  gitRef : GitReference := .parent
  inStore : Bool := false
  dummy : Bool := false
  error : Option Error := none
  /-- The requester of a failed fetch. Hoisting can place a failed node
      above its requester, so its parent is not sufficient evidence. -/
  requiredBy : Option String := none
  parent : Option String := none
  fsParent : Option String := none
  globalTop : Bool := false
  search : List String := []
  workspace : Bool := false
  synthesized : Bool := false
  deps : List Dependency := []
  overridePath : Option OverrideSet.Path := none
  overridden : Bool := false
  extensionApplied : Option Json := none
  moduleApplied : Option Json := none
  deriving Repr

namespace Node

def isRoot (n : Node) := n.location.isEmpty
def isLink (n : Node) := n.link.isSome
def target (n : Node) := n.link.getD n.location
def isTop (n : Node) := n.parent.isNone || n.globalTop
def resolveParent (n : Node) := n.parent <|> n.fsParent
def version (n : Node) := n.linkVersion.getD (n.pkg.text "version")
def packageName (n : Node) := n.pkg.text "name"

def pkgid (n : Node) : String :=
  let display := if n.isRoot && !n.packageName.isEmpty then n.packageName else n.name
  let alias := if !n.isRoot && !n.packageName.isEmpty && n.name != n.packageName then
      "npm:" ++ n.packageName ++ "@"
    else ""
  display ++ "@" ++ alias ++ n.pkg.text "version"

def candidate (n : Node) : Candidate :=
  { name := n.name, version := n.version, realpath := n.realpath, resolved := n.resolved
    isLink := n.isLink, workspace := n.workspace, gitRef := n.gitRef
    saved := ((n.pkg.get "_requested").get "saveSpec").string? }

def origin (n : Node) (opts : Options) (lock : Map Json) : Origin :=
  { ctx := ⟨n.realpath, opts.home⟩, installLinks := opts.installLinks, resolved := n.resolved
    locked := lock[n.location]?.getD .null }

def create (root location : String) (pkg : Json) (target : Option String := none) : Node :=
  let path := Path.absolute root location
  let realpath := target.map (Path.absolute root) |>.getD path
  let resolved := if target.isSome then "file:" ++ Path.relative (Path.parent path) realpath else ""
  { location, name := Workspaces.folderName path, path, realpath, pkg, link := target, resolved }

/-- An ancestor can enclose a package without installing it directly.
    Only a direct node_modules slot produces a parent/child relation. -/
def withAncestors (n : Node) (opts : Options) (ancestors : List String) : Node :=
  let nearest := ancestors.head?
  let parent := nearest.filter (fun loc => Location.dependency loc n.name == n.location)
  { n with parent, fsParent := if parent.isSome then none else nearest
           globalTop := opts.global && parent == some "", search := n.location :: ancestors }

def nonLink? (nodes : Map Node) (loc : String) : Option String := do
  let ancestor ← nodes[loc]?
  guard (!ancestor.isLink)
  return loc

def place (n : Node) (opts : Options) (nodes : Map Node) : Node :=
  n.withAncestors opts (if n.isRoot then [] else
    (Path.ancestors n.path).tail.filterMap fun path =>
      nonLink? nodes (Path.relative opts.root path))

/-- Only lexical directories can be reused. Whether they contain a package
    or a link must be checked against the current inventory on every move. -/
def directories (key : String × String) :=
  (Path.ancestors key.2).tail.map (Path.relative key.1)

abbrev DirectoryCache :=
  Std.DHashMap (String × String) fun key => {dirs : List String // dirs = directories key}

def placeCached (n : Node) (opts : Options) (nodes : Map Node)
    (previous fresh : DirectoryCache) : Node × DirectoryCache :=
  if n.isRoot then (n.withAncestors opts [], fresh)
  else
    let key := (opts.root, n.path)
    let dirs := match previous.get? key with
      | some hit => hit
      | none => ⟨directories key, rfl⟩
    (n.withAncestors opts (dirs.val.filterMap (nonLink? nodes)), fresh.insert key dirs)

/-- A rebuilt source may belong to many simultaneous candidates. Keep its
    declared list only when every freshly validated dependency agrees. -/
def withDeclarations (n : Node) (deps : List Dependency) : Node :=
  if n.deps = deps then n else {n with deps}

def scope (n : Node) (opts : Options) : Scope :=
  { top := n.isTop, globalTop := n.globalTop, inStore := n.inStore
    legacyPeerDeps := opts.legacyPeerDeps, workspaces := if n.isRoot then opts.workspaces else []
    workspaceOrder := opts.workspaceOrder }

def declared (n : Node) (result : Except String (List Dependency)) : Except Error Node :=
  match result with
  | .error msg => .error ⟨"", msg⟩
  | .ok deps => .ok (n.withDeclarations deps)

def declare (n : Node) (opts : Options) : Except Error Node :=
  if n.isLink then .ok {n with deps := []}
  else n.declared (Dependency.collect n.pkg (n.scope opts))

/-- A manifest is often shared by many placement attempts. Keep the result
    of collecting the original declarations separately from later edits
    to the installed dependencies (overrides, legacy peer policy). -/
structure Declaration where
  pkg : Json
  scope : Scope
  result : Except String (List Dependency)
  correct : result = Dependency.collect pkg scope

def Declaration.read (pkg : Json) (scope : Scope) (previous : Option Declaration) : Declaration :=
  letI : DecidableEq Json := fun a b =>
    withPtrEqDecEq withPtrEq (fun _ _ _ _ => rfl) a b (fun _ => Json.decideEq a b)
  match previous with
  | some old =>
    if old.pkg = pkg ∧ old.scope = scope then old
    else ⟨pkg, scope, Dependency.collect pkg scope, rfl⟩
  | none => ⟨pkg, scope, Dependency.collect pkg scope, rfl⟩

def declareCached (n : Node) (opts : Options) (previous : Option Declaration) :
    Except Error Node × Option Declaration :=
  if n.isLink then (n.declare opts, none)
  else
    let current := Declaration.read n.pkg (n.scope opts) previous
    (n.declared current.result, some current)

end Node

namespace RegistryAlias

open Package

structure Conflict where
  location : String
  slot : String
  locked : String
  requested : String
  deriving Repr, BEq

/-- Peer requirements constrain the provider's version. A project or
    workspace dependency also specifies the package occupying its slot.
    The edge spec here is the effective spec after applying overrides. -/
def target? (ctx : Spec.Context) (e : Dependency) : Option String := do
  guard (!e.kind.isPeer && e.kind != .workspace)
  let spec ← (Spec.resolve ctx e.name e.spec).toOption
  let (req, _) ← spec.registryTarget?
  req.name

def conflict? (ctx : Spec.Context) (e : Dependency) (n : Node) : Option Conflict := do
  guard (!n.isLink && !n.workspace && !n.isRoot && !n.packageName.isEmpty)
  guard (n.resolved.isEmpty || n.resolved.startsWith "https://" || n.resolved.startsWith "http://")
  let requested ← target? ctx e
  guard (requested != n.packageName)
  return ⟨n.location,e.name,n.packageName,requested⟩

def check (opts : Options) (src : Node) (d : Dependency) (n : Node) (v : Validation) : Validation :=
  if opts.repairRegistrySlots && (src.isRoot || src.workspace) &&
      (conflict? ⟨src.realpath,opts.home⟩ d n).isSome then {v with valid := false} else v

end RegistryAlias

structure Edge extends Dependency where
  src : String
  dest : Option String
  problem : Option Problem
  errors : List (String × Package.Spec.Error) := []
  overridePath : Option OverrideSet.Path := none
  selector : Option String := none
  deriving Repr, BEq, DecidableEq

/-- A batch can hold many virtual versions of the same root at once.
    Share an immutable edge only after checking its complete value. -/
def Edge.share (e : Edge) (previous : Option Edge) : Edge :=
  match previous with
  | some old => if old = e then old else e
  | none => e

structure Index where
  opts : Options
  order : List String
  nodes : Map Node
  slots : Std.HashMap (String × String) String
  lock : Map Json := {}
  directories : Node.DirectoryCache := {}
  declarations : Map Node.Declaration := {}

namespace Index

/-- A child supersedes its predecessor only when the parent is already
    registered. A parent arriving later adopts existing top nodes without
    detaching entries from the inventory (Arborist Node.root setter). -/
def retire (removed : Map Nat) (nodes : Map Node) (parent : String) (prior : Option String)
    (pos : Nat) : Map Nat :=
  match prior with
  | some old => if nodes.contains parent then removed.insert old pos else removed
  | none => removed

/-- A detached subtree consists of entries already registered. A later
    node at the same prefix can be an independent filesystem child. -/
def retained (removed : Map Nat) (pos : Nat) (loc : String) : Bool :=
  (Location.directories loc).all fun dir => removed[dir]?.getD 0 ≤ pos

def survivors (removed : Map Nat) (records : List Node) : List Node :=
  (records.zipIdx.filter (fun (n,i) => retained removed i n.location)).map Prod.fst

def inventory (opts : Options) (records : List Node) (locked : Json)
    (previous : Node.DirectoryCache) (prior : Map Node.Declaration) : Except Error (Index × Map Nat) := do
  let raw := Std.HashMap.ofList (records.map fun n => (n.location, n))
  let mut nodes : Map Node := {}
  let mut slots : Std.HashMap (String × String) String := ∅
  let mut removed : Map Nat := {}
  let mut pos := 0
  let mut directories : Node.DirectoryCache := {}
  let mut declarations : Map Node.Declaration := {}
  for record in records do
    let (placed, updated) := record.placeCached opts raw previous directories
    directories := updated
    let (result, saved) := placed.declareCached opts prior[placed.location]?
    let n ← result
    if let some hit := saved then declarations := declarations.insert n.location hit
    nodes := nodes.insert n.location n
    if let some parent := n.parent then
      let key := (parent,slotKey n.name)
      removed := retire removed nodes parent slots[key]? pos
      slots := slots.insert key n.location
    pos := pos + 1
  let mut members : Std.HashSet String := {}
  for (name, _) in opts.workspaces do
    if let some slot := slots[("", (slotKey name))]? then
      if let some child := nodes[slot]? then
        if (slotKey name) == (slotKey child.packageName) then
          members := members.insert slot
        if let some dest := nodes[child.target]? then
          if (slotKey name) == (slotKey dest.packageName) then members := members.insert child.target
  let targets := nodes
  nodes := nodes.map fun loc n =>
    let linkVersion := n.link.bind fun target => targets[target]?.map Node.version
    { n with workspace := !n.isRoot && members.contains loc, linkVersion }
  return ({ opts, nodes, slots, directories, declarations, order := records.map (·.location),
            lock := Std.HashMap.ofList locked.fields }, removed)

def build (opts : Options) (records : List Node) (locked : Json := .null)
    (previous : Node.DirectoryCache := {}) (prior : Map Node.Declaration := {}) : Except Error Index := do
  let (index,removed) ← inventory opts records locked previous prior
  if removed.isEmpty then return index
  let filtered := survivors removed records
  -- Recompute parents and declarations only on a collision. Detached
  -- entries must not remain reachable through caches or reverse edges.
  return (← inventory opts filtered locked index.directories index.declarations).1

def candidates (idx : Index) (src : Node) (d : Dependency) :=
  src.search.filterMap fun parent => idx.slots[(parent, d.indexKey)]?

/-- Search the parents in resolution order. A slot may be stale, so only
    a successful inventory lookup terminates the search. -/
def searchSlots (idx : Index) (key : String) (parents : List String) : Option (String × Node) :=
  parents.findSome? fun parent => do
    let loc ← idx.slots[(parent, key)]?
    let child ← idx.nodes[loc]?
    return (loc, child)

def resolve (idx : Index) (src : Node) (d : Dependency) : Option (String × Node) :=
  idx.searchSlots d.indexKey src.search

def bindWith (idx : Index) (src : Node) (d : Dependency)
    (check : Origin → Candidate → Validation × Option Validation.Saved) :
    Edge × Option Validation.Saved :=
  match idx.resolve src d with
  | none => ({ d with src := src.location, dest := none, problem := d.problem src.isTop false none }, none)
  | some (loc, child) =>
    let o := src.origin idx.opts idx.lock
    let o := if d.original.isSome then { o with ctx.base := idx.opts.root, resolved := "" } else o
    let checked := check o child.candidate
    let v := RegistryAlias.check idx.opts src d child checked.1
    let localChild := child.parent == some src.location
    ({ d with src := src.location, dest := some loc, problem := d.problem src.isTop localChild (some v)
              errors := checked.1.errors }, checked.2)

def bind (idx : Index) (src : Node) (d : Dependency) : Edge :=
  (idx.bindWith src d (fun o c => (d.validate o c, none))).1

abbrev Prior := Array (Option Validation.Saved)

/-- Position is only a lookup hint. Reordering a declaration or changing a
    provider cannot make an old result valid for a different input. -/
def row (idx : Index) (src : Node) (prior : Prior) (edges : Array Edge) :=
  src.deps.mapIdx fun i d =>
    let checked := idx.bindWith src d (d.checkCached (prior[i]?.join))
    (checked.1.share edges[i]?, checked.2)

end Index

structure Flags where
  extraneous : Bool := false
  dev : Bool := false
  optional : Bool := false
  devOptional : Bool := false
  peer : Bool := false
  deriving DecidableEq, Repr, Inhabited

/-- A dependency may have a declaration but no current provider. Index
    requests independently of whether an edge currently resolves. -/
def Index.requests (idx : Index) (loc : String) :=
  (idx.nodes[loc]?.map fun n => n.deps.map Dependency.indexKey).getD []

namespace Incoming

abbrev Rows := Map (List Edge)

/-- A destination has no entry when the ordered list is empty. -/
def present (edges : List Edge) :=
  if edges.isEmpty then none else some edges

def select (dest : String) (edges : List Edge) :=
  edges.filter (fun edge => edge.dest == some dest)

def collect (order : List String) (rows : Rows) (dest : String) :=
  order.flatMap fun loc => select dest (rows[loc]?.getD [])

/-- Each live slot is indexed by the installed name, which need not
    coincide with the package name in an aliased manifest. -/
def Named (idx : Index) : Prop :=
  ∀ (slot : String × String) (loc : String) (n : Node),
    idx.slots[slot]? = some loc → idx.nodes[loc]? = some n → (slotKey n.name) = slot.2

structure Stored (idx : Index) (rows : Rows) where
  entries : Rows
  providers : Map (List String)
  groups : ∀ (key loc : String), loc ∈ providers[key]?.getD [] ↔
    ∃ n, idx.nodes[loc]? = some n ∧ (slotKey n.name) = key
  named : Named idx
  inverse : ∀ dest : String, entries[dest]? = present (collect idx.order rows dest)

end Incoming

/-- Evidence needed to reuse outgoing edges during an ordinary insertion.
    Index and row updates invalidate this evidence at the type level. -/
structure AppendState (idx : Index) (rows : Map (List Edge)) where
  parents : Std.HashSet String
  owners : Map (List String)
  listed : ∀ loc : String, loc ∈ idx.nodes ↔ loc ∈ idx.order
  exactOwners : ∀ key : String, owners[key]?.getD [] =
    (idx.order.filter fun loc => (idx.requests loc).contains key).reverse
  covered : ∀ (loc : String) (n : Node), idx.nodes[loc]? = some n →
    ∀ dir ∈ Node.directories (idx.opts.root, n.path), dir ∈ parents
  regular : ∀ (loc : String) (n : Node), idx.nodes[loc]? = some n → n.isLink = false
  live : ∀ (slot : String × String) (loc : String), idx.slots[slot]? = some loc → loc ∈ idx.nodes
  bound : ∀ loc : String, rows[loc]? = idx.nodes[loc]?.map fun n => n.deps.map (idx.bind n)
  back : Option (Incoming.Stored idx rows) := none

structure Tree extends Index where
  outgoing : Map (List Edge)
  incoming : Map (List Edge)
  flags : Map Flags := {}
  checks : Map Index.Prior := {}
  appendState : Option (AppendState toIndex outgoing) := none

namespace Tree

def reverseEdges (idx : Index) (outgoing : Map (List Edge)) : Map (List Edge) := Id.run do
  let mut incoming : Map (List Edge) := {}
  for loc in idx.order do
    for edge in outgoing[loc]?.getD [] do
      if let some dest := edge.dest then
        incoming := incoming.alter dest (fun xs => some (edge :: xs.getD []))
  return incoming.map fun _ edges => edges.reverse

def connect (idx : Index) : Tree :=
  let outgoing := idx.nodes.map fun _ n => n.deps.map (idx.bind n)
  { idx with outgoing, incoming := reverseEdges idx outgoing }

/-- During placement only, carry validation results forward one iteration.
    Resolution, peer locality, errors and the reverse index are rebuilt. -/
def reconnect (idx : Index) (previous : Map Index.Prior) (edges : Map (List Edge) := {}) : Tree :=
  let rows := idx.nodes.map fun loc n =>
    idx.row n (previous[loc]?.getD #[]) (edges[loc]?.getD []).toArray
  let outgoing := rows.map fun _ row => row.map Prod.fst
  let checks := rows.map fun _ row => (row.map Prod.snd).toArray
  { idx with outgoing, incoming := reverseEdges idx outgoing, checks }

def build (opts : Options) (records : List Node) (locked : Json := .null)
    (previous : Option Tree := none) : Except Error Tree := do
  let idx ← Index.build opts records locked ((previous.map (·.directories)).getD {})
    ((previous.map (·.declarations)).getD {})
  return match previous with
    | some old => reconnect idx old.checks old.outgoing
    | none => connect idx

def node? (t : Tree) (loc : String) := t.nodes[loc]?
def edgesOut (t : Tree) (loc : String) := t.outgoing[loc]?.getD []
def edgesIn (t : Tree) (loc : String) := t.incoming[loc]?.getD []
def flagsAt (t : Tree) (loc : String) := t.flags[loc]?.getD {}
def all (t : Tree) := t.order.filterMap t.node?

end Tree

end Vnpm.Graph
