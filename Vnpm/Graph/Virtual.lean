import Vnpm.Graph.Flags
import Vnpm.Graph.Overrides
import Vnpm.Lockfile.Spec

namespace Vnpm.Graph.Virtual

open Config Package Package.Update

def consistent (ctx : Spec.Context) (resolved : String) : String := Id.run do
  if resolved.isEmpty then return ""
  let .ok spec := Spec.parse ctx resolved | return resolved
  return Lockfile.Legacy.normalized spec

def node (opts : Options) (loc : String) (info : Json) : Node :=
  let path := Path.absolute opts.root loc
  let named := if truthy (info.get "name") then info
    else info.set "name" (.str (Workspaces.folderName path))
  let pkg := Normalize.common named true
  let ctx : Spec.Context := ⟨opts.root, opts.home⟩
  let src := consistent ctx (info.text "resolved")
  let old := consistent ctx (info.text "_resolved")
  let resolved := if !src.isEmpty then src
    else if old.startsWith "file:" && truthy (info.get "_where") then "" else old
  { Node.create opts.root loc pkg with
    resolved, integrity := info.text "integrity" (pkg.text "_integrity")
    extensionApplied := (info.get? "packageExtensionsApplied").filter truthy
    moduleApplied := (info.get? "npmExtensionApplied").filter truthy }

def missing (loc target : String) : Error :=
  ⟨"EMISSINGTARGET", "Missing target in lock file: \"" ++ target ++ "\" is referenced by \"" ++
    loc ++ "\" but does not exist.\nTo fix:\n1. rm package-lock.json\n2. npm install"⟩

def link (opts : Options) (nodes : Map Node) (loc target : String) : Except Error Node := do
  let some dest := nodes[target]? | throw (missing loc target)
  return Node.create opts.root loc dest.pkg (some target)

def destination (root : String) (info : Json) : String :=
  Path.relative root (Path.absolute root (info.text "resolved"))

/-- Keep both the lock metadata of the link and the on-disk package of its target.
    Entries outside node_modules are mutable even when a lock exists. -/
def records (opts : Options) (pkg packages : Json) (localPkgs : Map Json) :
    Except Error (List Node) := do
  let mut ordinary := #[node opts "" pkg]
  let mut links := #[]
  for (loc, info) in packages.fields do
    if loc.isEmpty then continue
    if truthy (info.get "link") then links := links.push (loc, info)
    else ordinary := ordinary.push (node opts loc info)
  let mut known := Std.HashMap.ofList (ordinary.toList.map fun n => (n.location, n))
  let mut order := ordinary.map (·.location)
  for (loc, info) in links do
    let target := destination opts.root info
    let n ← link opts known loc target
    order := order.push loc
    known := known.insert loc n
    if let some pkg := localPkgs[target]? then
      if let some child := known[target]? then
        if (child.place opts known).parent.isNone then
          known := known.insert target {child with pkg}
  return order.toList.filterMap (fun loc => known[loc]?)

def lockMembers (root : String) (packages : Json) : Except Error (List (String × String)) := do
  let rules ← (Workspaces.patterns (packages.get "")).mapError (fun msg => ⟨Workspaces.configCode msg, msg⟩)
  if rules.positive.isEmpty then return []
  let entries := Std.HashMap.ofList packages.fields
  let keys := rules.virtual (packages.fields.map Prod.fst)
  let pairs := keys.map fun loc =>
    let m := Workspaces.member (Path.absolute root loc) (entries[loc]?.getD .null)
    (m.path, m.name)
  return (Workspaces.byName ((Workspaces.byName pairs).map Prod.swap)).map fun (key,path) =>
    (key.render,path)

/-- Compare the individual categories, without merging colliding declarations.
    A change of kind also invalidates the flags of the rest of the lock. -/
def suspect (tree : Tree) (state : Lockfile.State) : Except Error Bool := do
  if !state.loaded || state.ancient then return false
  let pkg := Normalize.dedupe (state.packages.get "")
  let peers := pkg.get "peerDependenciesMeta"
  let members ← lockMembers tree.opts.root state.packages
  let mut declared := members.map fun (name, path) =>
    ({name, spec := "file:" ++ path, kind := .workspace} : Dependency)
  for (key, kind) in [("devDependencies", Kind.dev), ("optionalDependencies", .optional),
      ("peerDependencies", .peer), ("dependencies", .prod)] do
    for (name, spec) in (pkg.get key).fields do
      let k := if kind == .peer && truthy ((peers.get name).get "optional") then .peerOptional else kind
      declared := {name, spec := spec.string?.getD "", kind := k} :: declared
  let edges := tree.edgesOut ""
  return declared.length != edges.length || declared.any (fun d =>
    !edges.any (fun e => e.name == d.name && e.kind == d.kind && e.spec == d.spec))

def withLockedFlags (tree : Tree) : Tree :=
  let flags := tree.nodes.map fun _ n =>
    if n.target.isEmpty then {} else Flags.fromLock (tree.lock[n.target]?.getD .null)
  {tree with flags}

def restore (tree : Tree) (state : Lockfile.State) : Except Error Tree := do
  if ← suspect tree state then return ← Flags.calculate tree
  return withLockedFlags tree

/-- Old lockfiles mark individual bundled children. Rebuild the first-level
    bundle list of their declaring parent, leaving transitive members alone. -/
def assignBundles (tree : Tree) : Tree := Id.run do
  let mut nodes := tree.nodes
  for n in tree.all do
    if n.target.isEmpty || !truthy (n.pkg.get "inBundle") then continue
    let some loc := n.parent | continue
    let some parent := nodes[loc]? | continue
    if truthy (parent.pkg.get "inBundle") || !parent.deps.any (·.indexKey == (slotKey n.name)) then continue
    let old := (parent.pkg.get "bundleDependencies").items
    let pkg := parent.pkg.set "bundleDependencies" (.arr (old ++ [.str n.name]))
    nodes := nodes.insert loc {parent with pkg}
  return {tree with nodes, appendState := none}

def build (opts : Options) (state : Lockfile.State) (pkg : Json) (localPkgs : Map Json) :
    Except Error Tree := do
  let state ← Lockfile.requireVirtual state
  let nodes ← records opts pkg state.packages localPkgs
  let tree ← Tree.build opts nodes state.packages
  let tree ← Overrides.applyRoot tree
  let version := Lockfile.numericVersion (state.originalVersion.getD .null)
  restore (if version < 2 then assignBundles tree else tree) state

end Vnpm.Graph.Virtual
