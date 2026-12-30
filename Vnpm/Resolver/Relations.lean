import Vnpm.Graph.Bundle

namespace Vnpm.Resolver

open Graph

def edge? (t : Tree) (parent name : String) : Option Edge :=
  let key := (slotKey name)
  (t.edgesOut parent).find? (·.indexKey == key)

def child? (t : Tree) (parent name : String) : Option Node :=
  t.slots[(parent, (slotKey name))]?.bind t.node?

def resolve? (t : Tree) (parent name : String) : Option Node := do
  let n ← t.node? parent
  (t.searchSlots (slotKey name) n.search).map Prod.snd

def descendant (t : Tree) (loc ancestor : String) : Bool :=
  (t.node? loc).any (·.search.contains ancestor)

namespace Nesting

/-- Short-circuit in this order. The library has observable getters and
    must not access an edge when the project boundary already matched. -/
inductive Field where
  | project | parent | globalTop | peer
  deriving Repr, DecidableEq

def rules : List (Field × Bool) :=
  [(.project,true),(.parent,false),(.globalTop,true),(.peer,false)]

def accepts (read : Field → Bool) : Bool :=
  rules.any fun (key, stop) => read key == stop

def field (t : Tree) (name loc : String) (n : Node) : Field → Bool
  | .project => n.isRoot
  | .parent => n.resolveParent.isSome
  | .globalTop => n.globalTop
  | .peer => (edge? t loc name).any (·.kind.isPeer)

end Nesting

def nestable (t : Tree) (name loc : String) : Bool :=
  (t.node? loc).any fun n => Nesting.accepts (Nesting.field t name loc n)

/-- Skip peer owners, but stop at project boundaries, top-level global
    packages and nodes with no resolution parent. -/
def deepest? (t : Tree) (start name : String) : Option String := do
  let n ← t.node? start
  n.search.find? (nestable t name)

def satisfies (t : Tree) (n : Node) (e : Edge) (detached : Option Node := none) : Bool := Id.run do
  let some src := (t.node? e.src) <|> detached.filter (·.location == e.src) | return false
  let o := src.origin t.opts t.lock
  let o := if e.selector.isSome then {o with ctx.base := t.opts.root, resolved := ""} else o
  let bundled := e.selector.isSome && t.nodes.contains n.location &&
    (Bundle.bundler t n.location).any (!·.isEmpty)
  let v := e.constrained o n.candidate e.selector bundled
  return (RegistryAlias.check t.opts src e.toDependency n v).valid

def sameContent (a b : Node) : Bool :=
  if a.name != b.name then false
  else if a.isRoot && b.isRoot then a.path == b.path
  else if !a.integrity.isEmpty && !b.integrity.isEmpty then a.integrity == b.integrity
  else if !a.resolved.isEmpty && !b.resolved.isEmpty then a.resolved == b.resolved
  else !a.packageName.isEmpty && a.packageName == b.packageName && !a.version.isEmpty && a.version == b.version

def equivalent (left right : Tree) (a b : Node) : Bool :=
  if a.isLink then
    a.name == b.name && b.isLink &&
      (left.node? a.target).any (fun x => (right.node? b.target).any (sameContent x))
  else sameContent a b

/-- Within one inventory a location denotes one object, even for an
    incomplete manifest without name or version. -/
def matchesIn (t : Tree) (a b : Node) := a.location == b.location || equivalent t t a b

def dependencySet (t : Tree) (roots : List String) (keep : Edge → Bool) :
    Except Graph.Error Locations :=
  Walk.reachableFrom (fun loc => ((t.edgesOut loc).filter keep).filterMap (·.dest))
    (roots.foldl Walk.Queue.push {}) t.nodes.size

def internal (t : Tree) (keep : Edge → Bool) (group : Locations) (loc : String) : Bool :=
  (t.edgesIn loc).all (fun e => !keep e || group.contains e.src)

/-- gather-dep-set drops nodes needed from outside, repeating because one
    removal can expose another outside edge. Each pass deletes at least one
    element, including in cyclic graphs. -/
def pruneExternal (t : Tree) (keep : Edge → Bool) (items : List String) : List String :=
  let group : Locations := .ofList items
  let smaller := items.filter (internal t keep group)
  if _h : smaller.length < items.length then pruneExternal t keep smaller else items
termination_by items.length
decreasing_by exact _h

def gather (t : Tree) (roots : List String) (keep : Edge → Bool) :
    Except Graph.Error Locations := do
  let reachable ← dependencySet t roots keep
  return .ofList (pruneExternal t keep reachable.toList)

def ignoredPeer (t : Tree) (current : Node) (ignored : List String) (e : Edge) : Bool :=
  !current.isTop && e.kind.isPeer && (t.node? e.src).any fun src =>
    src.parent == current.parent && ignored.contains src.name

def permits (t : Tree) (cur candidate : Node) (ignored : List String) (group : Locations)
    (e : Edge) : Bool :=
  ignoredPeer t cur ignored e || group.contains e.src || satisfies t candidate e

def canReplace (t : Tree) (cur candidate : Node) (ignored : List String := [])
    (sameRules := true) : Except Graph.Error Bool := do
  if cur.name != candidate.name || cur.packageName != candidate.packageName then return false
  if (!sameRules || cur.overridePath != candidate.overridePath) && !(t.edgesOut cur.location).isEmpty then return false
  let group ← gather t [cur.location] (fun e => e.dest != some cur.location && e.problem.isNone)
  return (t.edgesIn cur.location).all (permits t cur candidate ignored group)

def compareVersions (a b : Node) : Option Ordering := do
  let x ← SemVer.parse a.version
  let y ← SemVer.parse b.version
  return SemVer.cmp x y

def canDedupe (t : Tree) (n : Node) (prefer explicitRequest overridden := false) :
    Except Graph.Error Bool := do
  if (Bundle.bundler t n.location).any (!·.isEmpty) then return false
  let some parent := n.resolveParent.bind t.node? | return false
  let some grand := parent.resolveParent | return false
  if (t.edgesIn n.location).isEmpty then return true
  let some other := resolve? t grand n.name | return false
  if matchesIn t other n then return true
  if !(← canReplace t n other) then return false
  let order := compareVersions other n
  return prefer || order == some .eq || (!overridden && !n.overridden && order == some .gt) || explicitRequest

namespace PeerGroup

def follow (valid isPeer : Bool) := valid && isPeer

inductive Entry where
  | skip | include | top
  deriving Repr, DecidableEq

def entry (valid isPeer : Bool) : Entry :=
  if !valid then .skip else if isPeer then .top else .include

def Entry.accepts (isTop : Bool) : Entry → Bool
  | .skip => false
  | .include => true
  | .top => isTop

def enters (t : Tree) (e : Edge) :=
  (entry e.problem.isNone e.kind.isPeer).accepts ((t.node? e.src).any (·.isTop))

def relevant {α : Type} [BEq α] [Hashable α] (group : Std.HashSet α) (focus : α) :=
  group.contains focus

end PeerGroup

def peer (e : Edge) := PeerGroup.follow e.problem.isNone e.kind.isPeer

def peerUnion (t : Tree) (start : String) : Except Graph.Error Locations :=
  let both := fun loc => ((t.edgesOut loc).filter peer).filterMap (·.dest) ++
    ((t.edgesIn loc).filter peer).map (·.src)
  Walk.reachableFrom both (Walk.Queue.push {} start) t.nodes.size

structure PeerEntry where
  edge : Edge
  members : Locations

/-- The initial undirected union identifies possible entries. Only
    directed peer paths determine membership in a particular group. -/
def peerEntriesAt (t : Tree) (loc target : String) : Except Graph.Error (List PeerEntry) := do
  let entries := (t.edgesIn target).filter (PeerGroup.enters t)
  if entries.isEmpty then return []
  let reachable ← dependencySet t [target] peer
  if !PeerGroup.relevant reachable loc then return []
  return entries.map fun e => ⟨e,reachable⟩

def peerEntries (t : Tree) (loc : String) : Except Graph.Error (List PeerEntry) := do
  let group ← peerUnion t loc
  let mut out := []
  for target in group do
    for entry in ← peerEntriesAt t loc target do out := entry :: out
  return out.reverse

end Vnpm.Resolver
