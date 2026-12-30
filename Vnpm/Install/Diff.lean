import Vnpm.Install.Identity
import Vnpm.Resolver.Patches

namespace Vnpm.Install.Diff

open Graph Resolver

def includeRootDeps (enabled includeRoot hasNames : Bool) :=
  !enabled || (includeRoot && hasNames)

structure Index where
  tree : Tree
  children : Graph.Map (List String) := {}
  files : Graph.Map (List String) := {}

def index (t : Tree) : Index := Id.run do
  let mut idx : Index := {tree := t}
  for loc in t.order.reverse do
    let some n := t.node? loc | continue
    if let some p := n.parent then
      idx := {idx with children := idx.children.insert p (loc :: idx.children[p]?.getD [])}
    else if let some p := n.fsParent then
      idx := {idx with files := idx.files.insert p (loc :: idx.files[p]?.getD [])}
  return idx

/-- File children such as workspace targets are never replaced themselves.
    Their installed children belong to the enclosing diff. -/
def Index.kids (i : Index) (loc : String) : List String :=
  (loc :: i.files[loc]?.getD []).flatMap (fun p => i.children[p]?.getD [])

def keys {α : Type} [BEq α] [Hashable α] (actual ideal : List α) : List α :=
  let old := Std.HashSet.ofList actual
  actual ++ ideal.filter (!old.contains ·)

def linked (t : Tree) (loc : String) : List String :=
  (t.node? loc).toList.flatMap (·.link.toList)

def outgoing (t : Tree) (loc : String) : List String :=
  (t.edgesOut loc).filterMap (·.dest)

def scope (actual ideal : Index) (starts : List String) : Except Graph.Error (Option Locations) := do
  if starts.isEmpty then return none
  let a := actual.tree
  let i := ideal.tree
  let next := fun loc =>
    linked a loc ++ linked i loc ++ outgoing a loc ++ outgoing i loc
  let seen ← Walk.reachableFrom next (starts.foldl Walk.Queue.push {})
    (a.nodes.size + i.nodes.size + starts.length)
  let mut result := seen.insert ""
  for tree in [a, i] do
    for dest in outgoing tree "" do
      if starts.contains dest || (linked tree dest).any starts.contains then
        result := ((linked tree dest).foldl (·.insert ·) (result.insert dest))
  for loc in seen do
    for child in actual.children[loc]?.getD [] do
      if (a.flagsAt child).extraneous then result := result.insert child
  return some result

structure Options where
  inert : Locations := {}
  omitted : List String := []
  missingBins : Locations := {}
  patches : Patches.Plan := {}
  filterNodes : List String := []

structure Input where
  actual : Index
  ideal : Index
  options : Options
  filterSet : Option Locations

/-- Arborist compares the children listed by each parent. Inventory membership
    alone also includes physical link targets which are not dependency slots. -/
def childAt (tree : Tree) (children : Locations) (path : String) : Option Node :=
  if children.contains path then tree.node? path else none

/-- When the link target occupies its own slot, Arborist keeps the
    ordinary package at that location. Retain the requested file spec for
    extraction and lock metadata. Never stage a symlink to itself. -/
def materializedNode (n : Node) : Node :=
  if n.link == some n.location then {n with link := none, linkVersion := none} else n

def materialized (t : Tree) : Tree :=
  if t.nodes.any (fun _ n => n.link == some n.location) then
    {t with nodes := t.nodes.map (fun _ n => materializedNode n), appendState := none}
  else t

def oldIdentity (t : Tree) (n : Node) : Identity :=
  let patch := t.lock[n.location]?.bind fun data => ((data.get "patched").get "integrity").string?
  ⟨n.version, n.resolved, n.integrity, patch.filter (!·.isEmpty)⟩

def newIdentity (o : Options) (n : Node) : Identity :=
  ⟨n.version, n.resolved, n.integrity, o.patches.byLocation[n.location]?.map (·.integrity)⟩

def active (tree : Tree) (o : Options) (n : Node) :=
  !o.inert.contains n.location && !shouldOmit tree n o.omitted

inductive Edit where
  | add (desired : Node)
  | remove (old : Node)
  | change (old desired : Node)
  deriving Repr

def Edit.node : Edit → Node
  | .add n | .remove n | .change n _ => n

def Edit.action : Edit → Action
  | .add _ => .add
  | .remove _ => .remove
  | .change .. => .change

def Edit.desired? : Edit → Option Node
  | .add n | .change _ n => some n
  | .remove _ => none

/-- When the registry did not return a digest and the lock omits
    resolved URLs, changing the alias target is still a replacement.
    Empty names alone and links do not identify a different tarball. -/
def renamedArchive (a b : Node) : Bool :=
  !a.isLink && !b.isLink && a.resolved.isEmpty && b.resolved.isEmpty &&
    a.integrity.isEmpty && b.integrity.isEmpty &&
    !a.packageName.isEmpty && !b.packageName.isEmpty && a.packageName != b.packageName

def decideEdit (i : Input) (loc : String) (prior want : Option Node) : Option Edit :=
  let o := i.options
  let bundled := prior.isNone && (Bundle.bundler i.ideal.tree loc).any (!·.isEmpty)
  let forceChange := o.patches.removed.contains loc || prior.any fun a => want.any (renamedArchive a)
  let decision := action (prior.map (oldIdentity i.actual.tree)) (want.map (newIdentity o))
    loc.isEmpty bundled forceChange (!o.missingBins.contains loc)
  match decision, prior, want with
  | some .add, _, some n => some (.add n)
  | some .remove, some n, none => some (.remove n)
  | some .change, some a, some b => some (.change a b)
  | _, _, _ => none

structure Change where
  edit : Edit
  parent : String
  deriving Repr

structure Plan where
  changes : Array Change := #[]
  visits : List Change := []
  leaves : Array String := #[]
  unchanged : Array String := #[]
  removed : Array String := #[]
  ignored : Locations := {}
  selected : Option Locations := none
  deriving Repr

/-- Direct unchanged/removal lists precede changed subtrees. The
    traversal used for output visits siblings in stack order. -/
structure Section extends Plan where
  laterKept : Array String := #[]
  laterRemoved : Array String := #[]

def Section.finish (s : Section) : Plan :=
  {s.toPlan with unchanged := s.unchanged ++ s.laterKept, removed := s.removed ++ s.laterRemoved}

def walk (i : Input) (loc parent : String) (old new preserve : Bool) :
    Nat → Except Graph.Error Section
  | 0 => .error ⟨"EINVALIDTREE", "Diff traversal exceeded the number of installed locations"⟩
  | fuel + 1 => do
    let left := if old then i.actual.kids loc else []
    let right := if new && !preserve then i.ideal.kids loc else []
    -- A bundled child moves in the traversal order, but its node still
    -- comes from the actual parent's original children.
    let actualKids : Locations := .ofList left
    let idealKids : Locations := .ofList right
    -- Reparent all bundled children together. Reparenting moves them
    -- behind the ideal parent's existing ordinary children.
    let graft := loc != parent && !preserve && (i.ideal.tree.node? loc).any
      (fun n => !(n.pkg.get "bundleDependencies").items.isEmpty)
    let moved := if graft then (i.actual.children[loc]?.getD []).filter
      (fun p => (Bundle.bundler i.actual.tree p).isSome) else []
    let set := Std.HashSet.ofList moved
    let left := left.filter (!set.contains ·)
    let right := right.filter (!set.contains ·) ++ moved
    let mut out : Section := {}
    for path in keys left right do
      if i.filterSet.any (!·.contains path) then continue
      let prior := childAt i.actual.tree actualKids path
      let bundled := preserve || set.contains path
      let raw := if bundled then prior else childAt i.ideal.tree idealKids path
      let want := raw.filter (active i.ideal.tree i.options)
      if raw.isSome && want.isNone then out := {out with ignored := out.ignored.insert path}
      if prior.isNone && want.isNone then continue
      let change := if bundled && want.isSome then none else decideEdit i path prior want
      let next := if change.isSome then path else parent
      let below ← walk i path next prior.isSome want.isSome (bundled && want.isSome) fuel
      out := {out with ignored := out.ignored.union below.ignored}
      match change with
      | some edit =>
        let p := below.finish
        out := {out with
          changes := (out.changes.push ⟨edit, parent⟩) ++ p.changes
          visits := ⟨edit, parent⟩ :: (p.visits ++ out.visits)
          leaves := if p.changes.isEmpty then out.leaves.push path else out.leaves ++ p.leaves
          removed := if edit.action == .remove then out.removed.push path else out.removed
          laterKept := out.laterKept ++ p.unchanged
          laterRemoved := out.laterRemoved ++ p.removed}
      | none =>
        out := {out with
          changes := out.changes ++ below.changes, leaves := out.leaves ++ below.leaves
          visits := below.visits ++ out.visits
          unchanged := (out.unchanged.push path) ++ below.unchanged
          removed := out.removed ++ below.removed
          laterKept := out.laterKept ++ below.laterKept
          laterRemoved := out.laterRemoved ++ below.laterRemoved}
    return out

def calculate (actual ideal : Tree) (opts : Options := {}) : Except Graph.Error Plan := do
  let a := index actual
  let i := index (materialized ideal)
  let selected ← scope a i opts.filterNodes
  let input := Input.mk a i opts selected
  let result ← walk input "" "" true true false (actual.nodes.size + ideal.nodes.size + 1)
  let plan := {result.finish with selected}
  return if plan.changes.isEmpty then {plan with leaves := #[""]} else plan

end Vnpm.Install.Diff
