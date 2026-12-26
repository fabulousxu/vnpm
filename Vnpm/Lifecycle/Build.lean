import Vnpm.Lifecycle.Review
import Vnpm.Install.Rebuild

namespace Vnpm.Lifecycle.Build

open Graph Config ScriptIdentity

structure Settings where
  entries : Json.Fields := []
  ignore : Bool := false
  bypass : Bool := false
  bins : Bool := true
  strict : Bool := false
  payload : List String := []
  reviewOnly : Option Json.Fields := none
  owners : List String := []
  trustWorkspace : Bool := true

def settings (cfg : Layers) (entries : Json.Fields) : Settings :=
  {entries, ignore := cfg.flag "ignore-scripts", bypass := cfg.flag "dangerously-allow-all-scripts"
   bins := cfg.flag "bin-links", strict := cfg.flag "strict-allow-scripts"}

/-- Links into the isolated store receive bins at their logical locations
    but run lifecycle events only on the physical package. -/
structure Item where
  node : Node
  target : Node
  identity : Subject
  flags : Flags
  payload : Bool := false
  deriving Repr

def Item.storeLink (x : Item) := x.node.isLink && x.target.inStore

def Item.owner (x : Item) :=
  x.node.isRoot || x.target.isRoot || x.node.workspace || x.target.workspace

def Item.link (x : Item) := x.node.isLink && !x.target.inStore

def item (t : Tree) (idx : LinkIndex) (opts : Settings) (n target : Node) : Item :=
  let s := subject t idx target
  let payload := s.bundled || opts.payload.any fun p =>
    target.path == p || target.path.startsWith (p ++ "/")
  ⟨n,target,s,t.flagsAt target.location,payload⟩

def allowed (o : Settings) (x : Item) : Bool :=
  o.bypass || (!x.payload && ((o.trustWorkspace && x.node.workspace) || AllowScripts.verdict x.identity o.entries == some true))

def runnable (o : Settings) (x : Item) : Bool :=
  !o.ignore && !x.storeLink && allowed o x

def events (links : Bool) :=
  ["preinstall"] ++ (if links then ["prepare"] else []) ++ ["install","postinstall"]

def commands (x : Item) (links : Bool) : Json.Fields :=
  (events links).filterMap fun ev => do
    let body ← (x.target.pkg.get "scripts").get? ev
    guard (Package.Update.truthy body)
    return (ev,body)

def unreviewed (o : Settings) (links : Bool) (x : Item) : Bool :=
  let owner := if o.trustWorkspace then x.owner else x.node.isRoot || x.target.isRoot
  o.strict && !o.ignore && !o.bypass && !owner && !o.owners.contains x.target.realpath &&
    !x.storeLink && !x.payload && !(commands x links).isEmpty &&
    (AllowScripts.verdict x.identity (o.reviewOnly.getD o.entries)).isNone

structure Hook where
  item : Item
  event : String
  script : Json
  deriving Repr

def queue (o : Settings) (nodes : List Item) (event : String) : List Hook :=
  nodes.filterMap fun x => do
    guard (runnable o x)
    let cmd ← (x.target.pkg.get "scripts").get? event
    guard (Package.Update.truthy cmd)
    return ⟨x,event,cmd⟩

structure Batch where
  before : List (List Hook)
  bins : List Node
  after : List (List Hook)
  deriving Repr

def batch (o : Settings) (nodes : List Item) (links : Bool) : Batch :=
  let q := queue o nodes
  { before := [q "preinstall"] ++ (if links then [q "prepare"] else [])
    bins := if o.bins then nodes.map (·.node) else []
    after := [q "install",q "postinstall"] }

/-- A disk Link is an ordinary link for rebuild's target deduplication,
    even when its target lives in .store. The isolated reifier assigns
    its synthetic links to phases separately in LinkedBuild.split. -/
def split (t : Tree) (items : List Item) : List Item × List Item :=
  let (links,deps) := items.partition (·.node.isLink)
  let targets := Std.HashSet.ofList (links.map (·.target.location))
  let deps := deps.filter (fun x => t.opts.global || !targets.contains x.node.location)
  let cmp := fun (a b : Item) => Resolver.before t a.node b.node
  (deps.mergeSort cmp,links.mergeSort cmp)

/-- Refresh only script metadata on existing nodes. In particular, reading
    a package to discover a default install script cannot change the
    resolver's source, path, version or incoming edges. -/
def remember (n : Node) (scripts : Json) : Node :=
  {n with pkg := n.pkg.set "scripts" scripts}

def refresh (tree : Tree) (items : List Item) : Option Tree := Id.run do
  let mut changed := false
  let mut nodes := tree.nodes
  for x in items do
    let scripts := x.target.pkg.get "scripts"
    for loc in [x.target.location,x.node.location] do
      let some n := nodes[loc]? | continue
      if n.pkg.get "scripts" == scripts then continue
      changed := true
      nodes := nodes.insert loc (remember n scripts)
  return if changed then some {tree with nodes, appendState := none} else none

def scriptFlags (f : Flags) : Environment :=
  let flag := fun (b : Bool) => if b then "1" else ""
  [("npm_package_optional",flag f.optional),("npm_package_dev",flag f.dev),
   ("npm_package_peer",flag f.peer),("npm_package_dev_optional",flag (f.devOptional && !f.dev && !f.optional))]

def env (x : Item) (nodePath : String) (isolated := false) : Environment := Id.run do
  let n := x.target
  let nullable := fun (v : String) => if v.isEmpty then "null" else v
  let resolved := if isolated then n.resolved else nullable n.resolved
  let data := [("npm_package_resolved",resolved),("npm_package_integrity",nullable n.integrity)] ++
    scriptFlags x.flags
  if !n.inStore then return data
  let store := (n.name.splitOn "/").foldl (fun p _ => Path.parent p) n.path
  return ("NODE_PATH",store ++ (if nodePath.isEmpty then "" else ":" ++ nodePath)) :: data

end Vnpm.Lifecycle.Build
