import Vnpm.Install.Diff
import Vnpm.Resolver.Requirements

namespace Vnpm.Install.Isolated

open Graph Config Resolver

structure Options where
  omitted : List String := []
  inert : Locations := {}
  patches : Patches.Plan := {}

structure Branch where
  dirs : List String := []
  deps : List String := []
  optional : List String := []
  deriving Repr

/-- Allocate local proxies, then required store nodes, then optional
    store nodes. Store keys use a different order in hashGroups. -/
def edgeGroups {α : Type} (dirs deps optional : α) :=
  [(dirs,false,false),(deps,true,false),(optional,true,true)]

/-- Optional targets always go through the external proxy, including
    links. Inert nodes never enter a store group. -/
def acceptsTarget (stored optional near active : Bool) : Bool :=
  if stored then (optional || !near) && active else near

def targets (stored optional : Bool) (near : Node → Bool) (inert : Locations) (nodes : List Node) :=
  nodes.filterMap fun n =>
    if acceptsTarget stored optional (near n) (!inert.contains n.location) then some n.location else none

def hashGroups {α : Type} (dirs deps optional : List α) := deps ++ dirs ++ optional

def Branch.hashOrder (b : Branch) := hashGroups b.dirs b.deps b.optional

def declarationGroups := [("dependencies",""),("devDependencies","dev"),
    ("optionalDependencies","optional"),("peerDependencies","peer")]

def declared (pkg : Json) (omitted : List String) : Locations :=
  .ofList <| declarationGroups.flatMap fun (field,key) =>
    if key.isEmpty || !omitted.contains key then ((pkg.get field).fields.map Prod.fst) else []

def keepEdge (owner : Node) (omitted : List String) (e : Edge) : Bool :=
  !(owner.isRoot || owner.workspace) ||
    !((e.kind == .dev && omitted.contains "dev") || (e.kind.isOptional && omitted.contains "optional") ||
      (e.kind.isPeer && omitted.contains "peer"))

def peer (t : Tree) (node : Node) (name : String) : Option Node := do
  let (_,dst) ← t.toIndex.resolve node {name, spec := "*", kind := .peer}
  return dst

/-- Legacy peer resolution tests the provider before dereferencing it.
    A link back to the requesting workspace is a different provider. -/
def legacyTarget (t : Tree) (inert : Locations) (owner provider : Node) : Option Node :=
  if provider.location == owner.location || inert.contains provider.location then none
  else t.node? provider.target

/-- Resolve the same three edge groups used by createIsolatedTree. The
    contents of a peer can still be in the store under legacy-peer-deps. -/
def branch (t : Tree) (o : Options) (direct : Locations) (n : Node) : Branch := Id.run do
  let edges := (t.edgesOut n.location).filter fun e =>
    e.dest.isSome && !Bundle.explicit t e && keepEdge n o.omitted e
  let mut localTargets : Locations := {}
  let mut regular := #[]
  let mut optional := #[]
  for e in edges do
    let some dep := e.dest.bind t.node? | continue
    let some target := t.node? dep.target | continue
    if dep.isLink && dep.resolved.startsWith "file:" then localTargets := localTargets.insert dep.target
    if e.kind.isOptional then optional := optional.push target
    else if !n.isRoot || !target.workspace || direct.contains target.packageName then
      regular := regular.push target
  if t.opts.legacyPeerDeps then
    for (name,_) in (n.pkg.get "peerDependencies").fields do
      if edges.any (·.name == name) then continue
      let some provider := peer t n name | continue
      let some dest := legacyTarget t o.inert n provider | continue
      regular := regular.push dest
  let isLocal := fun (dst : Node) =>
    dst.workspace || dst.fsParent == some n.location || localTargets.contains dst.location
  let known := (regular ++ optional).map (·.name)
  for (name,info) in (n.pkg.get "peerDependenciesMeta").fields do
    if !Package.Update.truthy (info.get "optional") || known.contains name then continue
    let some provider := peer t n name | continue
    let some dest := t.node? provider.target | continue
    if dest.location != n.location && !isLocal dest && !o.inert.contains dest.location then
      optional := optional.push dest
  let required := regular.toList
  return ⟨targets false false isLocal o.inert required, targets true false isLocal o.inert required,
    targets true true isLocal o.inert optional.toList⟩

structure View where
  tree : Tree
  opts : Options
  direct : Locations
  members : List String
  external : List String
  branches : Graph.Map Branch

def View.out (g : View) (loc : String) := g.branches[loc]?.getD {}

def View.isMember (g : View) (loc : String) := g.members.contains loc

/-- The discovery stack and hash traversal have intentionally different
    orders. Only direct, non-bundled, active edges supply store packages. -/
def project (t : Tree) (opts : Options := {}) : Except Graph.Error View := do
  let some root := t.node? "" | throw ⟨"EINVALIDTREE","Missing linked root"⟩
  let direct := declared root.pkg opts.omitted
  let fs := (t.all.filter (·.fsParent == some "")).map (·.location)
  let mut members := (fs.filter fun loc => !(t.flagsAt loc).extraneous).toArray
  let mut seen : Locations := {}
  let mut stack := ("" :: fs).reverse
  let mut external := #[]
  let mut branches : Graph.Map Branch := {}
  let mut budget := stack.length
  for loc in t.order do
    budget := budget + (t.edgesOut loc).length
    let some n := t.node? loc | continue
    if !n.isLink then branches := branches.insert loc (branch t opts direct n)
  for _ in [:budget] do
    let loc :: rest := stack | break
    stack := rest
    if seen.contains loc then continue
    seen := seen.insert loc
    let some n := t.node? loc | throw ⟨"EINVALIDTREE","Unknown linked entry " ++ loc⟩
    for e in t.edgesOut loc do
      let some dest := e.dest.bind t.node? | continue
      if !Bundle.explicit t e && !shouldOmit t dest opts.omitted then stack := dest.location :: stack
    if fs.contains loc || fs.contains n.target then continue
    if n.isLink && n.resolved.startsWith "file:" then members := members.push n.target
    else if !n.isRoot && !n.workspace && !opts.inert.contains loc then external := external.push loc
  if !stack.isEmpty then throw ⟨"EINVALIDTREE","Linked discovery exceeded graph size"⟩
  return ⟨t,opts,direct,members.toList.eraseDups,external.toList,branches⟩

end Vnpm.Install.Isolated
