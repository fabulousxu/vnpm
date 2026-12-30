import Vnpm.Data.Collate
import Vnpm.Data.Inspect
import Vnpm.Graph.Bundle

namespace Vnpm.Arborist.Printable

open Graph Inspect

private def field := property false
private def str (s : String) := piece (quote s)
private def entry (name : String) (v : Piece) : Piece :=
  let label := piece (quote name ++ " => ")
  ⟨label.text ++ v.text, label.width + v.width, v.depth⟩

structure EdgeText where
  kind : String
  name : String
  spec : String
  src : Option String := none
  change : Option String := none
  dest : Option String := none
  error : Option String := none
  peerConflicted : Bool := false
  deriving Repr

def EdgeText.render (e : EdgeText) (out : Bool) : String :=
  let src := if out then "" else e.src.getD "\"\"" ++ " "
  let change := if out then (e.change.map (" overridden:" ++ ·)).getD "" else ""
  let dest := if out then (e.dest.map (" -> " ++ ·)).getD "" else ""
  let error := (e.error.map (" " ++ ·)).getD ""
  let conflict := if e.peerConflicted then " peerConflicted" else ""
  "{ " ++ src ++ e.kind ++ " " ++ e.name ++ "@" ++ e.spec ++ change ++ dest ++ error ++ conflict ++ " }"

def edge (e : Edge) (out : Bool) : String :=
  EdgeText.render {
    kind := e.kind.label, name := e.name, src := if e.src.isEmpty then none else some e.src
    spec := if e.rawSpec.isEmpty then "*" else e.rawSpec
    change := if e.rawSpec != e.spec && !e.spec.isEmpty then some e.spec else none
    dest := e.dest.filter (!·.isEmpty), error := e.problem.map Problem.label
  } out

structure Context where
  tree : Tree
  children : Graph.Map (List Node) := {}
  fsChildren : Graph.Map (List Node) := {}
  rules : Option OverrideSet.Table := none

def prepare (tree : Tree) : Context := Id.run do
  let mut ctx : Context := {tree}
  for n in tree.all do
    if let some parent := n.parent then
      ctx := {ctx with children := ctx.children.alter parent fun xs => some (n :: xs.getD [])}
    if let some parent := n.fsParent then
      ctx := {ctx with fsChildren := ctx.fsChildren.alter parent fun xs => some (n :: xs.getD [])}
  let rules := (tree.node? "").bind fun root =>
    (OverrideSet.compile ⟨tree.opts.root, tree.opts.home⟩ (root.pkg.get "overrides")).toOption
  return {ctx with rules}

private def groupField (level : Nat) (key kind : String) (xs : List Piece) : List Piece :=
  if xs.isEmpty then []
  else [field key (collection xs (level + 1) false false (kind ++ s!"({xs.length}) "))]

private def properties (ctx : Context) (n : Node) (level : Nat) : List Piece := Id.run do
  let t := ctx.tree
  let loc := n.location
  let flags := t.flagsAt loc
  let bundle := Bundle.bundler t loc
  let mut rows := [field "name" (str n.name)]
  if !n.packageName.isEmpty && n.packageName != n.name then
    rows := rows ++ [field "packageName" (str n.packageName)]
  if !n.version.isEmpty then rows := rows ++ [field "version" (str n.version)]
  rows := rows ++ [field "location" (str loc), field "path" (str n.path)]
  if n.path != n.realpath then rows := rows ++ [field "realpath" (str n.realpath)]
  if !n.resolved.isEmpty then rows := rows ++ [field "resolved" (str n.resolved)]
  let flag := fun (name : String) (b : Bool) => if b then [field name (piece "true")] else []
  rows := rows ++ flag "extraneous" flags.extraneous ++ flag "dev" flags.dev ++
    flag "optional" flags.optional ++ flag "devOptional" (flags.devOptional && !flags.dev && !flags.optional) ++
    flag "peer" flags.peer ++ flag "bundled" bundle.isSome
  if let some parent := bundle.filter (!·.isEmpty) then rows := rows ++ [field "bundler" (str parent)]
  rows := rows ++ flag "isProjectRoot" n.isRoot ++ flag "isWorkspace" n.workspace
  let bd := n.pkg.get "bundleDependencies"
  if !bd.items.isEmpty then rows := rows ++ [field "bundleDependencies" (render false (level+1) bd 10)]
  if let some err := n.error then
    let e := Json.obj [("code", .str err.code), ("path", .str (Config.Path.absolute n.path "package.json"))]
    rows := rows ++ [field "errors" (render false (level+1) (.arr [e]) 10)]
  if let some path := n.overridePath then
    if let some rules := ctx.rules then
      rows := rows ++ groupField level "overrides" "Map"
        ((rules.visible path).map fun r => entry r.key (render false (level+2) r.value 10))
  rows := rows ++ groupField level "edgesOut" "Map"
    ((Collate.sortBy (t.edgesOut loc) (·.name)).map fun e => entry e.name (piece (edge e true)))
  rows := rows ++ groupField level "edgesIn" "Set"
    ((Collate.sortBy (t.edgesIn loc) (·.src)).map fun e => piece (edge e false))
  if n.isRoot then
    rows := rows ++ groupField level "workspaces" "Map"
      (t.opts.workspaces.map fun (name,path) => entry name (str (Config.Path.relative t.opts.root path)))
  return rows

def brief (n : Node) (level : Nat) :=
  collection [field "location" (str n.location)] level false false
    (if n.isLink then "ArboristLink " else "ArboristNode ")

/-- Share the visited set across both groups and the link target. Once a
    location has been expanded, even a sibling branch sees only a reference. -/
def node (ctx : Context) (n : Node) (level : Nat) (seen : Locations) :
    Nat → Except String (Piece × Locations)
  | 0 => .error "Diagnostic tree nesting limit exceeded"
  | fuel+1 => do
    if seen.contains n.location then return (brief n level, seen)
    let mut visited := seen.insert n.location
    let mut rows := properties ctx n level
    let mut fs := #[]
    for c in Collate.sortBy (ctx.fsChildren[n.location]?.getD []) (·.path) do
      let (child, next) ← node ctx c (level + 2) visited fuel
      visited := next
      fs := fs.push child
    rows := rows ++ groupField level "fsChildren" "Set" fs.toList
    let mut deps := #[]
    for c in Collate.sortBy (ctx.children[n.location]?.getD []) (·.name) do
      let (child, next) ← node ctx c (level + 2) visited fuel
      visited := next
      deps := deps.push (entry c.name child)
    rows := rows ++ groupField level "children" "Map" deps.toList
    if let some loc := n.link then
      let some target := ctx.tree.node? loc | throw s!"Missing link target: {loc}"
      let (child, next) ← node ctx target (level + 1) visited fuel
      visited := next
      rows := rows ++ [field "target" child]
    let tag := if n.isLink then "ArboristLink " else "ArboristNode "
    return (collection rows level false false tag, visited)

def tree (t : Tree) : Except String String := do
  let some root := t.node? "" | throw "Missing tree root"
  let (doc, _) ← node (prepare t) root 0 {} (min 512 (t.nodes.size + 1))
  return doc.text

end Vnpm.Arborist.Printable
