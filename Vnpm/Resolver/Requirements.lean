import Vnpm.Resolver.Place
import Vnpm.Graph.Flags
import Vnpm.Package.Platform

namespace Vnpm.Resolver

open Graph Package

structure Replacement where
  location : String
  name : String
  version : String
  deriving Repr, BEq

structure Settings where
  placement : Place.Options := {}
  explicit : List EdgeId := []
  preferDedupe : Bool := false
  vulnerable : Node → Bool := fun _ => false
  replacements : List Replacement := []
  save : Bool := true
  requested : Bool := false
  /-- All nodes selected for applying requests enter the initial queue,
      even when an operation only removes edges or changes nothing. -/
  targets : List String := []
  follow : Bool := false
  prune : Bool := true
  /-- Explicit prune repeats removal even if there was no populated lock. -/
  pruneAll : Bool := false
  /-- Loading actual alongside ideal primes realpaths for known members. -/
  workspacePaths : Bool := false
  loaded : Bool := false
  suspect : Bool := false
  /-- Flags from the installed tree before any mutations by the resolver. -/
  transplanted : Option (Graph.Map Flags) := none
  omitted : List String := []
  engineStrict : Bool := false
  npm : String := ""
  node : String := ""
  host : Platform.Environment
  target : Platform.Environment

def Settings.requestedEdge (s : Settings) (e : Edge) :=
  s.explicit.contains (idOf e)

def Settings.refresh (s : Settings) (e : Edge) (n : Node) :=
  s.requestedEdge e || s.placement.updateNames.contains e.name || s.vulnerable n

def Settings.ignoreOptionalPeer (s : Settings) (e : Edge) : Bool :=
  e.kind == .peerOptional && !s.save && !s.requested

def bundled (t : Tree) (e : Edge) : Bool :=
  !Mutation.owned t e.src && Bundle.explicit t e

/-- Missing peerOptional edges do not initiate a new install. An existing
    invalid one is repaired for saved trees and explicit mutations. -/
def problem (t : Tree) (s : Settings) (failures : Locations) (e : Edge) : Bool :=
  if bundled t e then false
  else match e.dest.bind t.node? with
  | none => e.kind != .peerOptional || s.requestedEdge e
  | some n =>
    if failures.contains n.location then false
    else if e.problem.isSome then !s.ignoreOptionalPeer e
    else !n.workspace && s.refresh e n

def problems (t : Tree) (s : Settings) (failures : Locations) (conflicts : List EdgeId)
    (loc : String) :=
  (t.edgesOut loc).filter (fun e => !conflicts.contains (idOf e) && problem t s failures e)

/-- Top and depth are based on actual install parents, not filesystem
    parents. A workspace starts its own depth count. -/
def depth (t : Tree) (n : Node) :=
  (n.search.takeWhile fun loc => !(t.node? loc).any (·.isTop)).length

def top? (t : Tree) (n : Node) :=
  n.search.findSome? fun loc => (t.node? loc).filter (·.isTop)

def before (t : Tree) (a b : Node) : Bool :=
  if depth t a == depth t b then Collate.le (Collate.key a.path) (Collate.key b.path)
  else depth t a < depth t b

/-- Cache the physical depth and English collation key once per node in a
    sort. Recompute both for a different tree, including a moved package. -/
structure Ranked where
  node : Node
  level : Nat
  path : Collate.Key

def rank (t : Tree) (n : Node) : Ranked :=
  ⟨n, depth t n, Collate.key n.path⟩

def Ranked.before (a b : Ranked) : Bool :=
  if a.level == b.level then Collate.le a.path b.path
  else a.level < b.level

def orderNodes (t : Tree) (nodes : List Node) :=
  ((nodes.map (rank t)).mergeSort Ranked.before).map Ranked.node

theorem orderNodes_eq_mergeSort (t : Tree) (nodes : List Node) :
    orderNodes t nodes = nodes.mergeSort (before t) := by
  have ranked : (nodes.mergeSort (before t)).map (rank t) =
      (nodes.map (rank t)).mergeSort Ranked.before :=
    List.map_mergeSort fun _ _ _ _ => rfl
  rw [orderNodes, ← ranked, List.map_map]
  exact List.map_id _

/-- Path collation depends on the full path, even across placements.
    Depth and node data are always taken from the current tree. -/
abbrev PathKeys := Std.DHashMap String (fun path => {k : Collate.Key // k = Collate.key path})

def rememberPath (keys : PathKeys) (path : String) : Collate.Key × PathKeys :=
  match keys.get? path with
  | some k => (k.val, keys)
  | none =>
    let k := Collate.key path
    (k, keys.insert path ⟨k, rfl⟩)

theorem rememberPath_eq (keys : PathKeys) (path : String) :
    (rememberPath keys path).1 = Collate.key path := by
  unfold rememberPath
  split
  · rename_i k _
    exact k.property
  · rfl

def rankPending (t : Tree) (nodes : List Node) (keys : PathKeys) (acc : List Ranked) :
    List Ranked × PathKeys :=
  match nodes with
  | [] => (acc.reverse, keys)
  | n :: rest =>
    let saved := rememberPath keys n.path
    rankPending t rest saved.2 (⟨n, depth t n, saved.1⟩ :: acc)

theorem rankPending_eq (t : Tree) (nodes : List Node) (keys : PathKeys) (acc : List Ranked) :
    (rankPending t nodes keys acc).1 = acc.reverse ++ nodes.map (rank t) := by
  induction nodes generalizing keys acc with
  | nil => simp [rankPending]
  | cons n nodes ih =>
    rw [rankPending, ih, rememberPath_eq]
    simp [rank]

def orderCached (t : Tree) (nodes : List Node) (keys : PathKeys) : List Node × PathKeys :=
  let saved := rankPending t nodes keys []
  ((saved.1.mergeSort Ranked.before).map Ranked.node, saved.2)

theorem orderCached_eq (t : Tree) (nodes : List Node) (keys : PathKeys) :
    (orderCached t nodes keys).1 = nodes.mergeSort (before t) := by
  rw [← orderNodes_eq_mergeSort]
  simp only [orderCached, rankPending_eq, List.reverse_nil, List.nil_append, orderNodes]

theorem mem_rememberPath (keys : PathKeys) (path query : String) :
    query ∈ (rememberPath keys path).2 ↔ query = path ∨ query ∈ keys := by
  unfold rememberPath
  split
  · rename_i k h
    have hit : path ∈ keys := (Std.DHashMap.get?_eq_some_iff.mp h).choose
    simp only
    exact ⟨Or.inr, fun h => h.elim (fun eq => eq.symm ▸ hit) id⟩
  · simp only [Std.DHashMap.mem_insert, beq_iff_eq, show path = query ↔ query = path from eq_comm]

theorem mem_rankPending (t : Tree) (nodes : List Node) (keys : PathKeys) (acc : List Ranked)
    (query : String) :
    query ∈ (rankPending t nodes keys acc).2 ↔ query ∈ nodes.map Node.path ∨ query ∈ keys := by
  induction nodes generalizing keys acc with
  | nil => simp [rankPending]
  | cons n nodes ih =>
    rw [rankPending, ih, mem_rememberPath]
    simp only [List.map_cons, List.mem_cons]
    rw [or_assoc, or_left_comm]

theorem mem_orderCached (t : Tree) (nodes : List Node) (keys : PathKeys) (query : String) :
    query ∈ (orderCached t nodes keys).2 ↔ query ∈ nodes.map Node.path ∨ query ∈ keys :=
  mem_rankPending t nodes keys [] query

def omitFlags (f : Flags) (omitted : List String) : Bool :=
  (f.peer && omitted.contains "peer") || (f.dev && omitted.contains "dev") ||
    (f.optional && omitted.contains "optional") ||
    (f.devOptional && omitted.contains "optional" && omitted.contains "dev")

def shouldOmit (t : Tree) (n : Node) (omitted : List String) : Bool :=
  omitFlags (t.flagsAt n.location) omitted && (top? t n).any (fun p => p.isRoot || p.workspace)

namespace Optional

def ascend (optional : Bool) : Bool := !optional

/-- A target already in the seed region is protected even if another
    incoming edge points to it. Otherwise consult the source's live flag. -/
def active (intoSeed inert : Bool) : Bool := !intoSeed && !inert

def parents (t : Tree) (loc : String) : List String :=
  ((t.edgesIn loc).filter fun e => ascend e.kind.isOptional).map (·.src)

def consider (seeds inert : Locations) (e : Edge) : Bool :=
  active (e.dest.any seeds.contains) (inert.contains e.src)

end Optional

/-- Walk up only through required edges, then down, removing nodes with
    other live users. This requires flags calculated on the input tree. -/
def optionalSet (t : Tree) (inert : Locations) (loc : String) : Except Graph.Error Locations := do
  let seeds ← Walk.reachableFrom (Optional.parents t) (Walk.Queue.push {} loc) t.nodes.size
  gather t seeds.toList (Optional.consider seeds inert)

def deactivate (t : Tree) (inert : Locations) (loc : String) : Except Graph.Error Locations := do
  return (← optionalSet t inert loc).fold (init := inert) fun seen item => seen.insert item

structure Report where
  inert : Locations := {}
  engineWarnings : List Node := []

structure Failure where
  error : Graph.Error
  node : Option Node := none
  warnings : List Node := []
  deriving Repr

def compatible (s : Settings) (n : Node) : Bool :=
  Platform.engineOk n.pkg s.npm s.node && Platform.platformOk n.pkg s.target

def engineOk (s : Settings) (n : Node) : Bool :=
  (n.isRoot && Update.truthy (n.pkg.get "devEngines")) ||
    Platform.engineOk n.pkg s.npm s.node s.placement.force

/-- Required packages use the host. An optional branch uses the configured
    target, even when installation was forced. -/
def checkPackages (t : Tree) (s : Settings) (failures : List String) :
    Except Failure Report := do
  let mut inert : Locations := {}
  let mut warnings := []
  for loc in failures do
    let some n := t.node? loc | continue
    let some error := n.error | continue
    if !(t.flagsAt loc).optional then throw ⟨error, some n, []⟩
    inert ← (deactivate t inert loc).mapError fun e => ⟨e, some n, []⟩
  for n in t.all do
    if (t.flagsAt n.location).optional then
      if !inert.contains n.location && !compatible s n then
        inert ← (deactivate t inert n.location).mapError fun e => ⟨e, some n, warnings.reverse⟩
    else if !shouldOmit t n s.omitted then
      if !engineOk s n then
        if s.engineStrict then throw ⟨⟨"EBADENGINE", "Unsupported engine"⟩, some n, warnings.reverse⟩
        warnings := n :: warnings
      if !Platform.platformOk n.pkg s.host s.placement.force then
        throw ⟨⟨"EBADPLATFORM", "Unsupported platform"⟩, some n, warnings.reverse⟩
  return ⟨inert, warnings.reverse⟩

end Vnpm.Resolver
