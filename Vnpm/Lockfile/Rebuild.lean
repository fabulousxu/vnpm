import Vnpm.Lockfile.Consistent
import Vnpm.Lockfile.Legacy
import Vnpm.Lockfile.Serialize
import Vnpm.Resolver.Patches
import Vnpm.Install.Diff

namespace Vnpm.Lockfile.Rebuild

open Graph Resolver Config Package Package.Update

structure Input where
  tree : Tree
  patches : Patches.Plan := {}
  inert : Locations := {}
  extensions : Option String := none
  moduleHash : Option String := none
  omitResolved : Bool := false
  project : Option String := none

def Input.base (input : Input) := input.project.getD input.tree.opts.root

def registryDependency (t : Tree) (loc : String) : Bool :=
  let edges := t.edgesIn loc
  !edges.isEmpty && edges.all fun e =>
    (Spec.parse ⟨t.opts.root,t.opts.home⟩ e.spec).toOption.any (·.registry)

def script (pkg : Json) : Bool :=
  truthy (pkg.get "hasInstallScript") ||
    ["install", "preinstall", "postinstall"].any (fun key => truthy ((pkg.get "scripts").get key))

def mark (data : Json) (key : String) (on : Bool) :=
  if on then data.set key (.bool true) else data

def marked (data : Json) (f : Flags) : Json :=
  if f.extraneous then data.set "extraneous" (.bool true)
  else
    let out := mark (mark (mark data "peer" f.peer) "dev" f.dev) "optional" f.optional
    mark out "devOptional" (f.devOptional && !f.dev && !f.optional)

def metadata (input : Input) (n : Node) : Json := Id.run do
  let t := input.tree
  if n.isLink then
    return .obj [("resolved", .str (Path.relative t.opts.root n.realpath)), ("link", .bool true)]
  let mut data := copyMeta n.pkg (.obj [])
  let name := n.packageName
  if !name.isEmpty && (n.isRoot || n.name != name || Workspaces.folderName n.realpath != name) then
    data := data.set "name" (.str name)
  if n.isTop && truthy (n.pkg.get "devDependencies") then
    data := data.set "devDependencies" (n.pkg.get "devDependencies")
  if !n.integrity.isEmpty then data := data.set "integrity" (.str n.integrity)
  data := mark data "inBundle" (Bundle.bundler t n.location).isSome
  data := mark data "hasInstallScript" (script n.pkg)
  if let some patch := input.patches.byLocation[n.location]? then data := data.set "patched" patch.json
  if let some applied := n.extensionApplied then data := data.set "packageExtensionsApplied" applied
  if let some applied := n.moduleApplied then
    data := data.set "npmExtensionApplied" applied
  let resolved := relativeResolution t.opts n
  if !resolved.isEmpty && !(input.omitResolved && registryDependency t n.location) then
    data := data.set "resolved" (.str resolved)
  if n.isRoot then
    if let some hash := input.extensions then data := data.set "packageExtensionsHash" (.str hash)
    if let some hash := input.moduleHash then data := data.set "npmExtensionHash" (.str hash)
  return marked data (t.flagsAt n.location)

def stale (t : Tree) (n : Node) :=
  (t.flagsAt n.location).extraneous && !((n.location.splitOn "/").contains "node_modules") &&
    (n.fsParent.isNone || n.fsParent == some "")

def retain (input : Input) (n : Node) :=
  n.isRoot || (!stale input.tree n && !(input.inert.contains n.location && !truthy (n.pkg.get "version")))

/-- A symlinked project keeps the root record at the empty key. Other
    records and link targets are relative to the configured spelling,
    while the paths permitted for writes stay rooted at the real path. -/
def record (input : Input) (n : Node) : String × Json :=
  let data := metadata input n
  if input.base == input.tree.opts.root then (n.location,data)
  else
    let key := if n.isRoot then "" else Path.relative input.base n.path
    let value := if n.isLink then data.set "resolved" (.str (Path.relative input.base n.realpath)) else data
    (key,value)

def packages (input : Input) : Json :=
  Json.object (input.tree.all.filterMap fun n => do
    guard (retain input n)
    let pair := record input n
    guard (!n.isRoot || !pair.2.fields.isEmpty)
    return pair)

def incomingRank (src : String) : Nat × String :=
  let parts := src.splitOn "node_modules"
  (parts.length,parts.getLast?.getD "")

def bestEdge (t : Tree) (n : Node) : Option Edge :=
  let list := (t.edgesIn n.location).filter (·.problem.isNone)
  let sorted := Collate.sortBy list fun e => (incomingRank e.src).2
  (sorted.mergeSort fun a b => (incomingRank a.src).1 <= (incomingRank b.src).1).head?

def legacyEdges (edges : List Edge) := edges.filter (fun edge => !edge.kind.isPeer)

def legacySpec (base spec : String) :=
  match spec.dropPrefix? "file:" with
  | some path => "file:" ++ Path.relative base (Path.absolute base path.toString)
  | none => spec

def requires (edges : List Edge) (base : String) : Json :=
  Json.object <| (legacyEdges edges).map fun edge =>
    (edge.name, .str (legacySpec base edge.spec))

def savedVersion (kind : String) := kind == "file" || kind == "remote"

def gitVersion (kind fromKind : String) := kind == "git" || fromKind == "git"

def keepLegacyAddress (kind fromKind : String) :=
  !["git","file","directory"].contains fromKind && !["directory","git","file","remote"].contains kind

def legacy (input : Input) (n : Node) (out : Json) : Json := Id.run do
  let t := input.tree
  let root := t.opts.root
  let res := portable root t.opts.home root n.resolved
  let resolved := (Spec.parse ⟨root,t.opts.home⟩ res).toOption
  let fromKind := (resolved.map (·.type)).getD ""
  let edgeSpec := (bestEdge t n).bind fun e => do
    let src ← t.node? e.src
    (Spec.resolve ⟨src.realpath,t.opts.home⟩ n.name e.spec).toOption
  let req := edgeSpec <|> resolved
  let kind := (req.map (·.type)).getD ""
  let mut out := out
  if n.isRoot then out := out.set "name" (.str (if n.packageName.isEmpty then n.name else n.packageName))
  if n.isLink || (n.isRoot && input.base != root) then
    out := out.set "version" (.str ("file:" ++ Path.relative input.base n.realpath))
  else if savedVersion kind then
    out := out.assign "version" ((req.bind (·.save?)).map Json.str)
  else if gitVersion kind fromKind then
    out := (out.set "version" (.str n.resolved)).assign "from" (req.map fun s => .str s.request.raw)
  else if !n.isRoot && !n.packageName.isEmpty && n.name != n.packageName then
    out := out.set "version" (.str ("npm:" ++ n.packageName ++ "@" ++ n.version))
  else if !n.version.isEmpty then out := out.set "version" (.str n.version)
  if (Bundle.bundler t n.location).any (!·.isEmpty) then out := out.set "bundled" (.bool true)
  if !n.resolved.isEmpty && !n.isLink && keepLegacyAddress kind fromKind && !input.omitResolved then
    out := out.set "resolved" (.str n.resolved)
  if !n.integrity.isEmpty then out := out.set "integrity" (.str n.integrity)
  let f := t.flagsAt n.location
  if f.extraneous || !n.isLink then out := marked out f
  let edges := t.edgesOut n.target
  if !edges.isEmpty then
    out := out.set "requires" (if n.isRoot then .bool true else requires edges n.realpath)
  return out

def descend (input : Input) (idx : Install.Diff.Index) (n : Node) (prev : Json)
    (ancestors : Locations) : Nat → Except Graph.Error Json
  | 0 => .error ⟨"EINVALIDTREE", "Legacy lock traversal exceeded inventory"⟩
  | fuel + 1 => do
    let out := legacy input n prev
    let mut pairs := #[]
    for loc in idx.children[n.target]?.getD [] do
      let some child := idx.tree.node? loc | continue
      if ancestors.contains child.realpath then continue
      let value ← descend input idx child (.obj []) (ancestors.insert n.realpath) fuel
      pairs := pairs.push (child.name, value)
    if pairs.isEmpty then return out.erase "dependencies"
    return out.set "dependencies" (Json.object pairs.toList)

/-- Rebuild both representations from the same target. For v3 only the
    root of the legacy projection contributes to the final document. -/
def rebuild (s : State) (input : Input) : Except Graph.Error State := do
  let some root := input.tree.node? "" | throw ⟨"EINVALIDTREE", "Missing lock root"⟩
  let s := {s with
    data := s.data.set "packages" (packages input),
    extensions := input.extensions.map Json.str, npmExtension := input.moduleHash.map Json.str}
  if s.options.hidden || !below (outputVersion s) 4 then return s
  let data ← if below (outputVersion s) 3 then
      descend input (Install.Diff.index input.tree) root s.data {} (input.tree.nodes.size + 2)
    else pure (legacy input root s.data)
  return {s with data}

end Vnpm.Lockfile.Rebuild
