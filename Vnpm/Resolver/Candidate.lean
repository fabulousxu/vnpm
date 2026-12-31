import Vnpm.Resolver.Requirements
import Vnpm.Resolver.ExtensionRules
import Vnpm.Lockfile.Yarn
import Vnpm.Data.Object

namespace Vnpm.Resolver.Candidate

open Graph Package

structure Request where
  spec : Spec.Result
  root : Bool
  link : Bool
  owner : String
  full : Bool := true
  hint : Option Lockfile.Yarn.Hint := none
  deriving Repr

abbrev Fetch (m : Type → Type) := Request → m (Except Graph.Error Json)

structure Environment where
  tree : Tree
  settings : Settings
  overrides : Option OverrideSet.Table := none
  extensions : Extensions.Table := {}

structure Group where
  source : Node
  tree : Tree
  required : Locations := {}
  conflicts : List EdgeId := []
  /-- When trying a replacement from a peer, its source already lives in a virtual tree. -/
  parents : PeerReport.Sources := []

/-- An optional peer can already exist below the source. Its tree is
    the real inventory, never a reusable virtual root. -/
inductive Origin where
  | project | virtual
  deriving BEq

structure Proposal where
  edge : Edge
  group : Group
  dep : Node
  origin : Origin

def Proposal.reusableGroup (p : Proposal) : Option Group :=
  match p.origin with
  | .project => none
  | .virtual => some p.group

structure Conflict where
  edge : Edge
  parent : Option Edge
  current : Node
  source : Node
  explanation : PeerReport.Evidence
  deriving Repr

inductive Error where
  | graph (reason : Graph.Error)
  | conflict (detail : Conflict)
  deriving Repr

def Environment.create (tree : Tree) (settings : Settings) : Except Graph.Error Environment := do
  let some root := tree.node? "" | throw ⟨"", "missing project"⟩
  let rules := root.pkg.get "overrides"
  let extensions ← ExtensionRules.rules tree
  if !OverrideSet.hasKeys rules then return ⟨tree, settings, none, extensions⟩
  let table ← OverrideSet.compile ⟨tree.opts.root, tree.opts.home⟩ rules
  return ⟨tree, settings, some table, extensions⟩

def build (env : Environment) (source : Node) (nodes : List Node)
    (previous : Option Tree := none) (sourceRoot : Option Json := none) : Except Graph.Error Tree := do
  let opts := {env.tree.opts with root := source.realpath, workspaces := [], global := false}
  let tree ← Tree.build opts nodes .null previous
  let some table := env.overrides | return tree
  let some root := env.tree.node? "" | throw ⟨"", "missing override root"⟩
  Overrides.applyTable tree table (sourceRoot.getD root.pkg) (source.overridePath.getD [])
    false true (some source.pkg)

def sourceRoot (parents : PeerReport.Sources) : Option Json :=
  parents.head?.map (·.2.pkg)

def start (env : Environment) (source : Node) (parents : PeerReport.Sources := []) :
    Except Graph.Error Group := do
  let pkg := if source.isTop && !source.globalTop then source.pkg else source.pkg.erase "devDependencies"
  let root := {Node.create source.realpath "" pkg with resolved := pkg.text "_resolved"}
  let tree ← build env source [root] none (sourceRoot parents)
  return {source, tree, parents}

def internalDir (root base raw : String) : Bool :=
  if !raw.startsWith "file:../" && !raw.startsWith "file:./" then false
  else
    let target := Config.Path.absolute base (raw.drop 5).toString
    target == root || target.startsWith (root ++ "/")

def request (env : Environment) (group : Group) (src : Node) (edge : Edge) :
    Except Graph.Error Request := do
  let t := env.tree
  let opts := t.opts
  let o := src.origin opts t.lock
  -- A peer inside a temporary peer group is requested from the virtual
  -- candidate's own path. Prefetch on a placed package uses fromPath
  -- instead, which resolves relative to its source tarball.
  let base := if edge.kind.isPeer && src.path != group.source.path then src.path
    else if edge.selector.isSome then opts.root else (Validity.context o).base
  let ctx := {o.ctx with base}
  let spec ← (Spec.resolve ctx edge.name edge.spec).mapError fun e => ⟨e.code, e.message⟩
  let query : Request := {spec, root := src.isRoot || src.workspace, link := false, owner := src.location}
  let .path path := spec.source | return query
  if path.archive then return query
  let workspace := opts.workspaces.any (·.1 == edge.name)
  let localPath := internalDir opts.root group.source.realpath edge.rawSpec
  let installed := group.source.resolved.startsWith "file:" && !group.source.isLink
  if installed && opts.installLinks then
    let origin := (group.source.resolved.drop 5).toString
    let dest := Config.Path.absolute origin (edge.rawSpec.drop 5).toString
    let fixed ← (Spec.resolve ctx edge.name ("file:" ++ dest)).mapError fun e => ⟨e.code, e.message⟩
    return {query with spec := fixed}
  return {query with link := workspace || localPath || !opts.installLinks}

def workspace? (env : Environment) (edge : Edge) : Option Node := do
  guard (env.tree.opts.workspaces.any (·.1 == edge.name))
  let link ← child? env.tree "" edge.name
  guard (link.workspace && satisfies env.tree link edge)
  return link

def failureNode (root name : String) (err : Graph.Error) (owner : String) : Node :=
  {Node.create root (Location.dependency "" name) (.obj []) with error := some err, requiredBy := some owner}

def fromManifest (root : String) (q : Request) (name : String)
    (doc : Json) : Node := Id.run do
  let pkg := Normalize.common doc true
  if (pkg.text "version").isEmpty && q.spec.registry then
    return failureNode root name ⟨"EINCOMPLETEMANIFEST", "incomplete manifest for " ++ name ++ ", missing version"⟩ q.owner
  let loc := Location.dependency "" name
  if q.link then
    let target := Config.Path.relative root (q.spec.fetch?.getD "")
    return Node.create root loc pkg (some target)
  let resolved := pkg.text "_resolved"
  let resolved := if resolved.startsWith "file:" && Update.truthy (pkg.get "_where") then "" else resolved
  let gitRef := match q.spec.source with
    | .git g => GitReference.fetched (g.attrs.commit.getD "")
    | _ => .parent
  return {Node.create root loc pkg with resolved, integrity := pkg.text "_integrity", gitRef}

def fetched (g : Group) (edge : Edge) (q : Request)
    (answer : Except Graph.Error Json) : Node :=
  match answer with
  | .error err => failureNode g.source.realpath edge.name err q.owner
  | .ok doc => fromManifest g.source.realpath q edge.name doc

def Group.insert (g : Group) (env : Environment) (n : Node) (required : Bool) :
    Except Graph.Error Group := do
  let mut rows := g.tree.all.filter (·.location != n.location)
  if let some dest := n.link then
    if !g.tree.nodes.contains dest then rows := rows ++ [Node.create g.source.realpath dest n.pkg]
  let tree ← build env g.source (rows ++ [n]) (some g.tree) (sourceRoot g.parents)
  let req := if required then g.required.insert n.location else g.required.erase n.location
  return {g with tree, required := req}

def selectSecond (g : Group) (edge : Edge) (n : Node) :=
  edge.src.isEmpty && satisfies g.tree n edge

def candidateRequired (required : Bool) (kind : Kind) :=
  required && kind != .peerOptional

def tolerates (env : Environment) (g : Group) :=
  env.settings.placement.force || (!g.source.isRoot && !g.source.workspace && !env.settings.placement.strict)

def optionalAbsent (env : Environment) (g : Group) (e : Edge) : Bool :=
  e.kind == .peerOptional &&
    (resolve? env.tree g.source.location e.name).all (fun n => satisfies g.tree n e)

end Vnpm.Resolver.Candidate
