import Vnpm.Graph.Bundle
import Vnpm.Graph.Transform
import Vnpm.Graph.Listing
import Vnpm.Graph.Selection
import Vnpm.Data.Object

namespace Vnpm.Graph.Explain

open Config

def versionMatch (name : Option String) (range : SemVer.Range) (n : Node) : Bool :=
  (n.pkg.get "name").string? == name && range.satisfies (n.pkg.text "version")

def lookup (tree : Tree) (cwd arg : String) : List Node := Id.run do
  -- Arborist indexes a synthesized link before it has a package name.
  -- Path and version queries still inspect the full inventory.
  if Package.Name.validOld arg then return tree.all.filter (fun n => !n.synthesized && n.packageName == arg)
  let location := ((arg.replace "\\" "/").dropEndWhile (· == '/')).toString
  if let some node := tree.node? location then return [node]
  let relative := Path.relative tree.opts.root (Path.absolute cwd location)
  if let some node := tree.node? relative then return [node]
  let .ok spec := Package.Spec.parse ⟨tree.opts.root, tree.opts.home⟩ arg | return []
  if !["version", "range"].contains spec.type then return []
  let some range := SemVer.Range.parse spec.request.rawSpec | return []
  return tree.all.filter (versionMatch spec.request.name range)

def selected (tree : Tree) (cwd : String) (args : List String) (allowed : Locations) : List String :=
  ((args.flatMap (lookup tree cwd)).map (·.location)).eraseDups.filter fun loc =>
    allowed.isEmpty || allowed.contains loc

def errorData (node : Node) : Json := Id.run do
  let some err := node.error | return .obj []
  let path := node.realpath ++ "/package.json"
  if err.code == "EJSONPARSE" then
    let digits := ((err.message.splitOn " at position ")[1]?.getD "").takeWhile Char.isDigit
    let i := digits.toString.toNat?.getD 0
    return .obj [("position", .num ⟨i, 0⟩), ("code", .str err.code), ("systemError", .obj []),
                 ("path", .str path)]
  let some errno := [("ENOENT", -2), ("EISDIR", -21), ("ENOTDIR", -20)].lookup err.code |
    return .obj []
  let op := if err.code == "EISDIR" then "read" else "open"
  return .obj [("errno", .num ⟨errno, 0⟩), ("code", .str err.code), ("syscall", .str op), ("path", .str path)]

def identity (node : Node) : Json :=
  let name := if node.isTop then node.pkg.get "name" else .str node.name
  let base := (Json.obj [("name", name)]).assign "version" (node.pkg.get? "version")
  if node.error.isSome || node.packageName.isEmpty || !Package.Update.truthy (node.pkg.get "version") then
    (base.set "errors" (.arr [errorData node])).set "package" node.pkg
  else base

def annotate (tree : Tree) (n : Node) (value : Json) : Json :=
  let flags := tree.flagsAt n.location
  if flags.extraneous then value.set "extraneous" (.bool true)
  else .obj (value.fields ++ [
    ("dev", .bool flags.dev), ("optional", .bool flags.optional),
    ("devOptional", .bool flags.devOptional), ("peer", .bool flags.peer),
    ("bundled", .bool (Bundle.bundler tree n.location).isSome),
    ("overridden", .bool (Listing.overridden tree n))])

def edgeValue (tree : Tree) (edge : Edge) (origin : Json) : Json := Id.run do
  let mut row : Json := .obj [("type", .str edge.kind.label), ("name", .str edge.name), ("spec", .str edge.spec)]
  if edge.rawSpec != edge.spec then
    row := (row.set "rawSpec" (.str edge.rawSpec)).set "overridden" (.bool true)
  if Bundle.explicit tree edge then row := row.set "bundled" (.bool true)
  if let some error := edge.problem then row := row.set "error" (.str error.label)
  row := row.set "from" origin
  if let some n := tree.node? edge.src then
    row := row.assign "packageExtensions" (Transform.annotation "selector" edge.name n.extensionApplied)
    row := row.assign "npmExtension" (Transform.annotation "extensionPoint" edge.name n.moduleApplied)
  return row

def retained (edge : Edge) : Bool := edge.problem.isNone || edge.src.isEmpty

/-- A disk scan registers ordinary siblings before scoped ones, then descends.
    Workspace links are wired to the root after loading the member manifests. -/
def registration (tree : Tree) (edge : Edge) : Nat := Id.run do
  let some node := tree.node? edge.src | return 0
  if node.isRoot then return if tree.opts.workspaces.isEmpty then 0 else 3
  -- Replacing Node.package detaches and re-registers *all* of its
  -- edges, after the ordinary scan. Declarative rules run last.
  if node.extensionApplied.isSome then return 2 * tree.order.length + 10
  if node.moduleApplied.isSome then return 2 * tree.order.length + 9
  if node.isTop then return 1
  return 4 + 2 * (node.location.splitOn "/node_modules/").length +
    if node.name.startsWith "@" then 1 else 0

def reasons (tree : Tree) (loc : String) :=
  ((tree.edgesIn loc).filter retained).mergeSort (fun a b => registration tree a ≤ registration tree b)

structure Context where
  tree : Tree
  chosen : Locations
  links : Map (List String)
  incoming : Tree → String → List Edge := reasons

def context (tree : Tree) (chosen : List String) : Context :=
  let links := tree.all.foldr (fun n (acc : Map (List String)) =>
    match n.link with
    | none => acc
    | some dest => acc.alter dest fun xs => some (n.location :: xs.getD [])) {}
  {tree, chosen := .ofList chosen, links}

def workspaceValue (t : Tree) (n : Node) : Json :=
  if (t.edgesOut "").any (fun e => e.kind == .workspace && e.name == n.packageName && e.dest.isNone)
  then .null else .bool n.workspace

/-- Completed primary explanations are shared. Links in linksIn are expanded
    afresh. A path-local revisit only describes the manifest at the cycle. -/
def produce (ctx : Context) (loc : String) (seen : Locations) (cache : Map Json) (primary : Bool) :
    Nat → Except Error (Json × Map Json)
  | 0 => .error ⟨"", "explanation depth exceeded"⟩
  | fuel + 1 => do
    if primary then
      if let some value := cache[loc]? then return (value, cache)
    let some node := ctx.tree.node? loc | throw ⟨"", "missing explanation node " ++ loc⟩
    let mut memo := cache
    let mut result := Json.obj [("location", .str node.path)]
    if !node.isRoot then
      result := identity node
      if seen.contains loc then return (result, memo)
      let path := seen.insert loc
      let mut edges := #[]
      for edge in ctx.incoming ctx.tree loc do
        let (origin, next) ← produce ctx edge.src path memo true fuel
        edges := edges.push (edgeValue ctx.tree edge origin)
        memo := next
      result := .obj (result.fields ++ [("location", .str loc), ("isWorkspace", workspaceValue ctx.tree node),
        ("dependents", .arr edges.toList)])
      let mut links := #[]
      for link in ctx.links[loc]?.getD [] do
        let (item, next) ← produce ctx link path memo false fuel
        links := links.push item
        memo := next
      if !links.isEmpty then result := result.set "linksIn" (.arr links.toList)
    if !primary then return (result, memo)
    if ctx.chosen.contains loc then result := annotate ctx.tree node result
    return (result, memo.insert loc result)

def explain (tree : Tree) (locations : List String) : Except Error (List Json) := do
  let ctx := context tree locations
  let mut memo := {}
  let mut results := #[]
  for loc in locations do
    let (item, next) ← produce ctx loc {} memo true (tree.nodes.size + 1)
    results := results.push item
    memo := next
  return results.toList

end Vnpm.Graph.Explain
