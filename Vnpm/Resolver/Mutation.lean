import Vnpm.Graph.Append
import Vnpm.Resolver.CanPlace
import Vnpm.Graph.Overrides
import Vnpm.Data.Collate

namespace Vnpm.Resolver

open Graph

abbrev EdgeId := String × String

def idOf (e : Edge) : EdgeId := (e.src, e.name)

namespace Mutation

/-- Rebuild placement and incoming edges after a move. Existing nodes
    keep their declared edges, including overrides and legacy peer policy.
    Fresh declarations are collected in their new scope. -/
def reconnect (t : Tree) (records : List Node) (fresh : List String := [])
    (legacy := false) : Except Graph.Error Tree := do
  let opts := {t.opts with legacyPeerDeps := t.opts.legacyPeerDeps || legacy}
  let idx ← Index.build opts records (.obj t.lock.toList) t.directories t.declarations
  let nodes := idx.nodes.map fun loc n =>
    if fresh.contains loc then n
    else match t.node? loc with
      | some prev => {n with deps := prev.deps}
      | none => n
  let idx := {idx with nodes, opts := t.opts}
  let rebuilt := if legacy && !t.opts.legacyPeerDeps then Tree.reconnect idx t.checks t.outgoing
    else Graph.Append.prepare idx t.checks t.outgoing
  Overrides.applyProject rebuilt true

def retained (drop : Locations) (n : Node) : Bool :=
  !n.search.any drop.contains

def remove (t : Tree) (drop : Locations) : Except Graph.Error Tree := do
  if drop.isEmpty then return t
  if drop.contains "" then throw ⟨"", "cannot remove project root"⟩
  reconnect t (t.all.filter (retained drop))

def children (t : Tree) (loc : String) : List Node :=
  Collate.sortBy (t.all.filter (·.parent == some loc)) (·.location)

def below (t : Tree) (loc : String) : List String :=
  let fs := Collate.sortBy (t.all.filter (·.fsParent == some loc)) (·.location)
  ((children t loc) ++ fs.flatMap (fun p => children t p.location)).map (·.location)

def exclusive (t : Tree) (loc : String) :=
  gather t [loc] fun e => e.dest != some loc && e.problem.isNone

/-- Preorder by physical children, followed by children of filesystem
    tops. A deleted subtree is never visited again. -/
def prune (t : Tree) (policy : Policy) (pending : List String) (descend : Bool) :
    Nat → Except Graph.Error Tree
  | 0 => if pending.isEmpty then .ok t else .error ⟨"", "prune traversal exceeded inventory"⟩
  | fuel + 1 => do
    let loc :: rest := pending | return t
    let some n := t.node? loc | return ← prune t policy rest descend fuel
    if ← canDedupe t n policy.preferDedupe policy.explicitRequest then
      let next ← remove t (← exclusive t loc)
      return ← prune next policy rest descend fuel
    let more := if descend then below t loc else []
    prune t policy (more ++ rest) descend fuel

def deduplicate (t : Tree) (policy : Policy) (loc : String) (descend := false) :=
  prune t policy [loc] descend t.nodes.size

def descendants (t : Tree) (policy : Policy) (target name : String) : Except Graph.Error Tree := do
  let mut tree := t
  for n in t.all do
    if n.name != name || n.isTop || !descendant tree n.location target then continue
    tree ← deduplicate tree policy n.location
    if tree.nodes.contains n.location then
      for kid in children tree n.location do
        tree ← deduplicate tree policy kid.location
  return tree

structure Obsolete where
  deps : Locations := {}
  peers : Locations := {}
  warn : List Edge := []

def owned (t : Tree) (loc : String) : Bool :=
  (t.node? loc).any (fun n => n.workspace || n.isRoot)

/-- Collect deletion candidates before replacing. Keep separately the
    peer groups whose incoming requests need to be scheduled again. -/
def obsolete (t : Tree) (old fresh : Node) (ignored : List EdgeId) :
    Except Graph.Error Obsolete := do
  let mut deps : Locations := {}
  let mut peers : Locations := {}
  let mut warn := []
  for e in t.edgesOut old.location do
    if fresh.deps.any (·.indexKey == e.indexKey) then continue
    let some loc := e.dest | continue
    for dep in ← gather t [loc] (fun d => d.dest != some loc) do deps := deps.insert dep
  for e in t.edgesIn old.location do
    if !e.kind.isPeer || ignored.contains (idOf e) || satisfies t fresh e then continue
    let some src := t.node? e.src | throw ⟨"", "missing peer owner"⟩
    if src.parent != old.parent then continue
    for entry in ← peerEntries t src.location do
      let some loc := entry.edge.dest | throw ⟨"", "missing peer entry"⟩
      if old.parent != some loc && !owned t entry.edge.src then
        let keep := fun (d : Edge) => d.dest != some loc && !ignored.contains (idOf d)
        for dep in ← gather t [loc] keep do peers := peers.insert dep
      else warn := e :: warn
  return ⟨deps, peers, warn.reverse⟩

/-- A replacement can itself occupy the name requested by one of its
    dependencies (notably a registry alias). Until that request is placed
    below it, the invalid edge resolves back to the replacement. It is
    not a stale descendant and must not seed removal of the new package. -/
def externallyRequired (loc : String) (incoming : List Edge) : Bool :=
  incoming.any fun e => e.src != loc && !e.kind.isOptional && e.problem.isNone

/-- Absence remains legal for an exclusively optional slot. Preserve
    Arborist's pruning decision in that case. -/
def brokenTargets (loc : String) (incoming outgoing : List Edge) : List String :=
  (outgoing.filter (·.problem.isSome)).filterMap fun edge =>
    edge.dest.filter (fun target => target != loc || !externallyRequired loc incoming)

/-- The former dependencies of a replacement can now lead back to it
    through a valid peer. Removing the replacement would also suppress
    re-evaluation of its displaced consumers. Keep its slot until the
    resolver has had a chance to nest their required versions. -/
structure Cleanup where
  drop : Locations
  deferred : Bool

def preserveDisplaced (loc : String) (incoming : List Edge) (candidates : Locations) : Cleanup :=
  if incoming.any (fun e => e.src != loc && !e.kind.isOptional && e.problem == some .invalid) then
    ⟨candidates.erase loc, candidates.contains loc⟩
  else ⟨candidates, false⟩

def deletionCandidates (t : Tree) (loc : String) (oldDeps : Locations) : Except Graph.Error Locations := do
  let mut roots := brokenTargets loc (t.edgesIn loc) (t.edgesOut loc)
  for dep in oldDeps do
    if t.nodes.contains dep then roots := (← exclusive t dep).toList ++ roots
  gather t roots (fun e => e.src != loc && e.dest != some loc && e.problem.isNone)

def invalidated (t : Tree) (loc : String) (oldDeps : Locations) : Except Graph.Error Cleanup :=
  (deletionCandidates t loc oldDeps).map (preserveDisplaced loc (t.edgesIn loc))

/-- Node.replace keeps installed children when two spellings of one
    CaseInsensitiveMap key select different paths. Only the contents
    of the old node_modules directory follow the replacement. -/
structure Move where
  before : String
  after : String

structure Change where
  tree : Tree
  installed : Node
  needEvaluation : List Node := []
  warn : List Edge := []
  move : Option Move := none
  deferred : Bool := false

def clone (t : Tree) (target : String) (dep : Node) : Node :=
  let loc := Location.dependency target dep.name
  let dst := dep.link.map fun _ => Config.Path.relative t.opts.root dep.realpath
  let pkg := (dst.bind t.node?).map Node.pkg |>.getD dep.pkg
  let n := Node.create t.opts.root loc pkg dst
  {n with resolved := if dep.isLink then n.resolved else dep.resolved
          error := dep.error, requiredBy := dep.requiredBy, integrity := dep.integrity,
          gitRef := dep.gitRef, extensionApplied := dep.extensionApplied,
          moduleApplied := dep.moduleApplied}

/-- Arborist's root setter registers the slot before bringing an unattached
    link target into the inventory. An existing target keeps its position,
    and a link to its own location occupies just one slot. -/
def placementRows (t : Tree) (fresh : Node) (pkg : Json) : List Node :=
  match fresh.link with
  | none => [fresh]
  | some dest =>
    if dest == fresh.location || t.nodes.contains dest then [fresh]
    else [fresh, {Node.create t.opts.root dest pkg with name := fresh.name}]

def Move.location (m : Move) (loc : String) : String :=
  match loc.dropPrefix? (m.before ++ "/node_modules/") with
  | some suffix => m.after ++ "/node_modules/" ++ suffix.copy
  | none => loc

/-- Links inside the subtree keep pointing to outside targets, and links
    from elsewhere follow a moved target. Rebuild physical ancestry and
    edge destinations in reconnect, after all paths have changed. -/
def Move.node (m : Move) (root : String) (n : Node) : Node :=
  let loc := m.location n.location
  let dst := n.link.map m.location
  if loc == n.location && dst == n.link then n
  else
    let moved := Node.create root loc n.pkg dst
    {n with location := loc, path := moved.path, realpath := moved.realpath, link := dst,
            resolved := if n.isLink then moved.resolved else n.resolved}

def Move.obsolete (m : Move) (out : Obsolete) : Obsolete :=
  {out with deps := .ofList (out.deps.toList.map m.location),
            peers := .ofList (out.peers.toList.map m.location)}

def replacement? (prev fresh : Node) : Option Move :=
  if prev.location != fresh.location && !fresh.isLink then
    some ⟨prev.location, fresh.location⟩
  else none

def insert (t : Tree) (target : String) (dep : Node) (legacy : Bool) (ignored : List EdgeId) :
    Except Graph.Error Change := do
  let fresh := clone t target dep
  let old := child? t target fresh.name
  if old.isNone then
    if let some (tree, installed) := Graph.Append.tryInsert? t target fresh legacy then
      return {tree, installed}
  let move := old.bind (replacement? · fresh)
  let mut records := t.all
  if let some prev := old then
    records := records.filter fun n =>
      n.location != prev.location && !(fresh.isLink && n.search.contains prev.location)
    if let some move := move then
      records := records.map (move.node t.opts.root)
  let added := placementRows t fresh dep.pkg
  let next ← reconnect t (records ++ added) (added.map (·.location)) legacy
  let some installed := next.node? fresh.location | throw ⟨"", "missing installed node"⟩
  let some prev := old | return {tree := next, installed}
  let out ← obsolete t prev installed ignored
  let out := (move.map (·.obsolete out)).getD out
  let cleanup ← invalidated next installed.location out.deps
  let pruned ← remove next cleanup.drop
  let mut needs := []
  for n in pruned.all do
    if out.peers.contains n.location then
      for e in pruned.edgesIn n.location do
        if let some src := pruned.node? e.src then
          if !needs.any (fun (m : Node) => m.location == src.location) then needs := src :: needs
  let tree ← remove pruned out.peers
  return ⟨tree, installed, needs.reverse, out.warn, move, cleanup.deferred⟩

end Mutation
end Vnpm.Resolver
