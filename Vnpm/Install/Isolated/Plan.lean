import Vnpm.Install.Isolated.Layout
import Vnpm.Install.Output

namespace Vnpm.Install.Isolated

open Graph Config

/-- A declared workspace first appears under its package name, then as a
    store link. Diff uses the last descriptor at a path, in insertion order. -/
def Layout.byPath (l : Layout) : List Item := Id.run do
  let mut paths := #[]
  let mut rows : Graph.Map Item := {}
  for item in l.all do
    if !rows.contains item.path then paths := paths.push item.path
    rows := rows.insert item.path item
  return paths.toList.filterMap (rows[·]?)

def Layout.node (l : Layout) (e : Item) : Except Graph.Error Node := do
  let some n := l.view.tree.node? e.origin | throw ⟨"EINVALIDTREE","Missing logical origin " ++ e.origin⟩
  let pkg := n.pkg.erase "bundleDependencies"
  let node := Node.create l.view.tree.opts.root e.path pkg e.target
  return {node with name := e.name, resolved := e.resolved, inStore := e.kind == .store}

def consumer (l : Layout) (e : Item) : Option String := do
  if e.owner.isEmpty || l.view.isMember e.owner then return e.owner
  return base (← l.keys[e.owner]?)

def slot (l : Layout) (e : Item) : Option (String × String) := do
  let n ← l.view.tree.node? e.origin
  if e.kind == .store then return (base (← l.keys[e.origin]?), package n)
  if e.kind == .bundled then return (← n.parent, n.name)
  if e.kind == .member then return ("",package n)
  if e.kind != .link then none
  let name := if l.view.isMember e.origin && !n.packageName.isEmpty then n.packageName else n.name
  return (← consumer l e,name)

/-- Only direct package slots may enter the write plan. Check the whole
    relative path as well: an external project can be a target, never an
    implicit location to create a node_modules subtree. -/
def permittedWrite (l : Layout) (e : Item) :=
  BinLinks.safe e.path && e.physical && (slot l e).any fun (parent,name) =>
    slotName name && e.path == Location.dependency parent name

structure Task (l : Layout) where
  item : Item
  allowed : permittedWrite l item = true

def tasks (l : Layout) (items : List Item) : Except Graph.Error (List (Task l)) := do
  let mut out := #[]
  for item in items do
    if !item.physical then continue
    if h : permittedWrite l item then out := out.push ⟨item,h⟩
    else throw ⟨"EINSTALL","Unsafe linked install destination: " ++ item.path⟩
  return out.toList

structure Filter where
  names : List String := []
  includeRoot : Bool := false
  enabled : Bool := true

def Filter.allows (f : Filter) (name : String) : Bool :=
  f.names.isEmpty || f.names.contains name

/-- Reachability in the isolated graph. Starting at a workspace link
    includes its physical target and its transitive dependencies. -/
def selection (l : Layout) (f : Filter) : Except Graph.Error (Option Locations) := do
  let g := l.view
  let members := if f.enabled then g.members.filter fun loc =>
      (g.tree.node? loc).any (fun n => f.names.contains (package n))
    else []
  let includeRoot := Diff.includeRootDeps f.enabled f.includeRoot (!f.names.isEmpty)
  let next := fun loc => (g.out loc).hashOrder
  let roots := if includeRoot then next "" else []
  if members.isEmpty && roots.isEmpty then return none
  let starts := members ++ roots
  let seen ← Walk.reachableFrom next (starts.foldl Walk.Queue.push {}) (g.tree.nodes.size + starts.length)
  let mut chosen : Locations := {}
  for e in l.byPath do
    if e.kind == .store || e.kind == .bundled then
      if seen.contains e.origin then chosen := chosen.insert e.path
    else if e.kind == .undeclared then
      if members.contains e.origin then chosen := chosen.insert e.path
    else if (e.owner.isEmpty && (includeRoot || (e.kind == .member && members.contains e.origin))) ||
        (!e.owner.isEmpty && seen.contains e.owner) then
      chosen := chosen.insert e.path
  return some chosen

structure Observed where
  present : Locations := {}
  missingBins : Locations := {}

structure Plan where
  changes : List Item := []
  retainedLinks : List Item := []
  report : Diff.Plan := {}

/-- reify.js builds the synthetic actual map with the first descriptor
    at a path. The ideal side of diff.js uses the last. In particular,
    a package linked from a previous install may appear first as a
    workspace-like node and then as a link with a registry resolution. -/
def firstAtPath (items : List Item) : Graph.Map Item :=
  items.foldr (fun e m => m.insert e.path e) {}

def resolutionChanged (before after : Item) : Bool :=
  before.target.isSome && after.target.isSome && before.resolved != after.resolved

def plan (l : Layout) (f : Filter) (obs : Observed) : Except Graph.Error Plan := do
  let allowed ← selection l f
  let active := l.byPath.filter fun e => !allowed.any (!·.contains e.path)
  -- The synthetic actual wrapper contains the entries that still match;
  -- new paths follow them in ideal order.
  let (existing,fresh) := active.partition (fun e => obs.present.contains e.path)
  let updates := existing.filter (fun e => obs.missingBins.contains e.path)
  -- A different descriptor alone is visible in the report. The
  -- filesystem observation already verified the real target of the link.
  let items := updates ++ fresh
  let first := firstAtPath l.all
  let mut changes := #[]
  for e in existing do
    let old := first[e.path]?.getD e
    if obs.missingBins.contains e.path || resolutionChanged old e then
      changes := changes.push (Diff.Change.mk (.change (← l.node old) (← l.node e)) "")
  for e in fresh do
    changes := changes.push (Diff.Change.mk (.add (← l.node e)) "")
  let links := existing.filter (fun e => e.target.isSome && !obs.missingBins.contains e.path)
  return ⟨items,links,{changes,visits := changes.toList.reverse}⟩

/-- Use the original nodes for provenance, source policy and integrity.
    Each distinct store key is extracted only once. -/
def fetchPlan (l : Layout) (p : Plan) : Except Graph.Error Diff.Plan := do
  let mut todo := #[]
  for e in p.changes do
    if e.kind != .store && e.kind != .bundled then continue
    let some n := l.view.tree.node? e.origin | throw ⟨"EINVALIDTREE","Missing fetch origin"⟩
    let node := {n with inStore := e.kind == .store}
    todo := todo.push (Diff.Change.mk (.add node) "")
  return {changes := todo,visits := todo.toList.reverse}

end Vnpm.Install.Isolated
