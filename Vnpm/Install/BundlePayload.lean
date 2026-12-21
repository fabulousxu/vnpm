import Vnpm.Install.Rebuild
import Vnpm.Graph.Actual

namespace Vnpm.Install.BundlePayload

open Graph Resolver Config

def declared (n : Node) :=
  !n.isRoot && !n.isLink && !(n.pkg.get "bundleDependencies").items.isEmpty

/-- A node read from an unpacked bundle has a physical identity, not
    independent authority to select a URL or an executable source. -/
def allowed (owner : String) (n : Node) :=
  !owner.isEmpty && n.location.startsWith (owner ++ "/node_modules/") &&
  Materialize.writable n && !n.isLink && n.resolved.isEmpty && n.integrity.isEmpty &&
  (n.pkg.get? "_resolved").isNone && (n.pkg.get? "_integrity").isNone

structure Child (owner : String) where
  node : Node
  valid : allowed owner node = true

def child (opts : Graph.Options) (owner parent name : String) (pkg : Json) :
    Except Graph.Error (Child owner) := do
  let loc := Location.dependency parent name
  let pkg := (pkg.erase "_resolved").erase "_integrity"
  let n := {Node.create opts.root loc pkg with parent := some parent}
  if h : allowed owner n then return ⟨n,h⟩
  throw ⟨"EINSTALL","Unsafe bundled dependency: " ++ loc⟩

structure Packet where
  owner : String
  contents : List (Child owner)

structure Inventory where
  tree : Tree
  supplied : Locations := {}
  removed : Locations := {}
  dropped : Locations := {}

/-- Recompute the external-user fixed point over shadowed siblings and
    their dependencies. An edge from outside the set keeps its target. -/
def shadowed (t : Tree) (owners : List String) : Except Graph.Error Locations := do
  let mut roots := #[]
  for loc in owners do
    let some parent := (t.node? loc).bind (·.parent) | continue
    for n in Mutation.children t loc do
      if let some other := Resolver.resolve? t parent n.name then roots := roots.push other.location
  if roots.isEmpty then return {}
  let unused ← gather t roots.toList (fun _ => true)
  return unused.filter fun loc => (t.node? loc).any (fun n => !n.workspace && Materialize.writable n)

/-- Reconnect only the observed package slots. Missing bundle members
    cannot create speculative downloads. Keep the solver's checked tree
    separate from the inventory discovered in archives. -/
def attach (t : Tree) (packets : List Packet) (complete := false) : Except Graph.Error Inventory := do
  if packets.isEmpty then return {tree := t}
  let mut placed : Graph.Map Node := {}
  let mut order := #[]
  for p in packets do
    if !(t.node? p.owner).any declared then
      throw ⟨"EINVALIDTREE","Not a bundling package: " ++ p.owner⟩
    for item in p.contents do
      let n := item.node
      if placed.contains n.location then throw ⟨"EINVALIDTREE","Duplicate bundled path: " ++ n.location⟩
      let some parent := n.parent | throw ⟨"EINVALIDTREE","Missing bundle owner"⟩
      if parent != p.owner && !placed.contains parent then
        throw ⟨"EINVALIDTREE","Unknown bundled ancestor: " ++ parent⟩
      placed := placed.insert n.location n
      order := order.push n.location
  if order.isEmpty then return {tree := t}
  let supplied : Locations := .ofList order.toList
  let retained := t.all.filter (fun n => !supplied.contains n.location)
  let added := order.toList.filterMap (placed[·]?)
  let next ← Mutation.reconnect t (retained ++ added) order.toList
  for loc in order do
    let some n := next.node? loc | throw ⟨"EINVALIDTREE","Missing bundled entry: " ++ loc⟩
    if n.parent != (placed[loc]?.bind (·.parent)) || !Materialize.writable n then
      throw ⟨"EINVALIDTREE","Bundle placement mismatch: " ++ loc⟩
  let dropped ← shadowed next (packets.map (·.owner))
  let tree ← Flags.calculate (← Mutation.remove next dropped)
  let removed := if complete then {} else supplied.filter (fun loc =>
    (tree.flagsAt loc).extraneous && (Bundle.bundler tree loc).isNone)
  return {tree,supplied,removed,dropped}

/-- Reify reads the bin paths of unpacked bundle members in the new
    directory. The original installation is still intact in our transaction. -/
abbrev Mounts := Graph.Map (String × String)

def binView (mounts : Mounts) (loc path : String) : Option String := do
  let some (dest,stage) := mounts[loc]? | return path
  guard (path.startsWith (dest ++ "/node_modules/"))
  let rel := (path.drop (dest.length + 1)).toString
  guard (BinLinks.safe rel)
  return stage ++ "/" ++ rel

/-- An already materialized child can still need a link or a build,
    even when expansion to all unchanged bundle members was disabled. -/
def buildOnly (inventory : Inventory) (p : Diff.Plan) : List Node :=
  p.changes.toList.filterMap fun c => do
    let .change _ desired := c.edit | none
    guard (inventory.supplied.contains desired.location)
    guard (!p.ignored.contains desired.location)
    return desired

/-- Only new non-bundled changes are individual install operations.
    The enclosing archive publishes its own children as one directory. -/
def independent (inventory : Inventory) (change : Diff.Change) :=
  !inventory.supplied.contains change.edit.node.location

def actions (inventory : Inventory) (p : Diff.Plan) : Diff.Plan :=
  {p with changes := p.changes.filter (independent inventory)
          unchanged := p.unchanged.filter (!inventory.supplied.contains ·)
          visits := p.visits.filter (independent inventory)}

end Vnpm.Install.BundlePayload
