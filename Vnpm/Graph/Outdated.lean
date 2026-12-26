import Vnpm.Graph.Selection
import Vnpm.Registry.ReleasePolicy
import Vnpm.Data.Collate

namespace Vnpm.Graph.Outdated

open Registry Package Config

structure Subject where
  target : Spec.Request
  expected : String
  display : String
  kind : String
  current : Option String
  path : Option String
  location : Option String
  dependent : String
  dependedBy : String
  workspace : Option String
  deriving Repr, BEq

def category (kind : Graph.Kind) : String :=
  if kind.isOptional then "optionalDependencies"
  else if kind.isPeer then "peerDependencies"
  else if kind == .dev then "devDependencies"
  else "dependencies"

/-- outdated.js inspects the resolved node, falling back to the declaration
    when there is no provider. Only an edge has a prod getter. -/
def omitted (flags : Flags) (skipped : List Value) (kind : Kind) (installed : Bool) : Bool :=
  (flags.dev && skipped.contains (.text "dev")) || (flags.peer && skipped.contains (.text "peer")) ||
  (flags.optional && skipped.contains (.text "optional")) ||
  (!installed && kind == .prod && skipped.contains (.text "prod"))

def subjects (t : Tree) (edges : List Edge) (allowed : Locations) (skipped : List Value)
    (globalChildren := false) : List Subject :=
  edges.filterMap fun e => do
    let source ← t.node? e.src
    guard (globalChildren || allowed.isEmpty || allowed.contains source.target)
    let dest := e.dest.bind t.node?
    let flags := (dest.map fun n => t.flagsAt n.location).getD
      {dev := e.kind == .dev, optional := e.kind.isOptional, peer := e.kind.isPeer}
    guard (!omitted flags skipped e.kind dest.isSome)
    let kind := category e.kind
    guard (e.problem != some .missing || kind == "dependencies")
    let ctx : Spec.Context := ⟨t.opts.root, t.opts.home⟩
    let spec ← (Spec.parse ctx (e.name ++ "@" ++ e.spec)).toOption
    let (target, _) ← spec.registryTarget?
    let actual ← target.name
    let request ← (Spec.request (some actual) "*").toOption
    let alias := spec.type == "alias"
    let display := if alias then e.name ++ (e.spec.drop 3).toString else e.name
    let expected := if alias then target.rawSpec else e.spec
    let dependent := if globalChildren then "global" else source.name
    let dependedBy := if globalChildren || source.name.isEmpty then "global" else source.location
    let workspace := if !globalChildren && source.workspace then some source.pkgid else none
    return {
      target := request, display, expected, kind, current := dest.bind (fun n => (n.pkg.get "version").string?),
      path := dest.map (·.path), location := dest.map (·.location), dependent, dependedBy, workspace}

/-- The synchronous scan descends into links immediately. Arborist loads
    workspace targets after direct children. Use a stable order within
    each group when reading the whole inventory. -/
def inventory (t : Tree) : List String :=
  let (members, direct) := t.order.partition fun loc => (t.node? loc).any (·.workspace)
  direct ++ members

def collect (t : Tree) (cfg : Layers) (args members : List String) : Except Error (List Subject) := do
  let skipped := cfg.values "omit"
  let allowed ← if !members.isEmpty then Selection.workspaces t members (cfg.flag "include-workspace-root")
    else if cfg.get "workspaces" == some (.flag false) then Selection.withoutWorkspaces t
    else pure {}
  if !args.isEmpty then
    let edges := args.flatMap fun name => t.all.flatMap fun node =>
      if node.name == name then t.edgesIn node.location else []
    return subjects t edges.eraseDups allowed skipped
  let all := cfg.flag "all"
  if t.opts.global then
    let edges := t.all.filterMap fun n => do
      let src ← n.parent
      guard (all || src.isEmpty)
      return {name := n.name, spec := "*", src, dest := some n.location, problem := none : Edge}
    return subjects t edges allowed skipped true
  let ws := (t.edgesOut "").filterMap fun edge => do
    let node ← t.node? (← edge.dest)
    let target ← t.node? node.target
    guard target.workspace
    return target.location
  let nodes := if all then inventory t else "" :: ws
  return subjects t ((nodes.flatMap t.edgesOut).eraseDups) allowed skipped

structure Row extends Subject where
  wanted : String
  latest : String
  homepage : Option Json
  deriving Repr, BEq

def reportable (current : Option String) (wanted latest : String) : Bool :=
  (current.getD "").isEmpty || current != some wanted || wanted != latest

def compareVersions (item : Subject) (doc : Json) (opts : Pick.Options) :
    Except Pick.Error (Option Row) := do
  let wanted := (← Pick.pick doc item.expected opts).text "version"
  let latest := (← Pick.pick doc "*" opts).text "version"
  if !reportable item.current wanted latest then return none
  return some ⟨item, wanted, latest, doc.get? "homepage"⟩

def sorted (rows : List Row) : List Row :=
  rows.mergeSort fun a b =>
    if a.display == b.display then Collate.le (Collate.key a.dependent) (Collate.key b.dependent)
    else Collate.le (Collate.key a.display) (Collate.key b.display)

end Vnpm.Graph.Outdated
