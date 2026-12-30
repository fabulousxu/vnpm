import Vnpm.Install.Command
import Vnpm.SemVer.StrictRange
import Vnpm.Lockfile.Rebuild
import Vnpm.Lockfile.YarnTree

namespace Vnpm.Install.Save

open Config Graph Resolver Package

structure Policy where
  command : String
  save : Bool
  useLock : Bool
  dry : Bool
  globalMode : Bool
  updated : Bool

def Policy.project (p : Policy) :=
  !p.dry && !p.globalMode && p.command != "ci"

def Policy.manifests (p : Policy) := p.project && p.save

def Policy.lock (p : Policy) := p.project && p.useLock && (p.save || p.updated)

def Policy.hidden (p : Policy) := !p.globalMode && !p.dry

def hiddenFile := "node_modules/.package-lock.json"

def Policy.permits (p : Policy) (rel : String) :=
  (p.hidden && (rel == hiddenFile || rel == "yarn.lock")) ||
  (p.lock && rel == "package-lock.json") ||
  (p.manifests && (rel == "package.json" || rel.endsWith "/package.json"))

/-- updateNodes reads edge.spec before deciding whether a destination
    is optional. An absent edge is distinct from an edge without a child. -/
def Policy.missingAdd (p : Policy) (t : Tree) (updateAll : Bool) (input : Requests.Prepared) : Bool :=
  p.manifests && (input.missingName || (!updateAll &&
    input.resolvedAdd.any fun (loc,name) => (edge? t loc name).isNone))

def savePrefix (cfg : Layers) :=
  if cfg.flag "save-exact" then "" else cfg.string "save-prefix" "^"

def registrySpec (pre version raw name packageName : String) (isRange : Bool) :=
  let requested := Dependencies.savedRange pre version raw isRange
  if name == packageName then requested else "npm:" ++ packageName ++ "@" ++ requested

def specification (pre : String) (parent child : Node) (e : Edge) (req : Spec.Result) : String := Id.run do
  if let some (target, kind) := req.registryTarget? then
    return registrySpec pre child.version target.rawSpec e.name child.packageName (kind.type == "range")
  match req.source with
  | .git g =>
    let some repo := g.hosted | return g.save
    if !repo.auth.isEmpty || repo.scheme == "https" then
      return "git+" ++ (repo.https.dropPrefix "git+").toString
    return repo.shortcut
  | .path file =>
    if e.kind == .workspace then return Dependencies.preferred pre child.version
    return "file:" ++ Path.relative parent.realpath file.fetch
  | _ => return req.save?.getD req.request.rawSpec

/-- reify.js only compares a secondary range when a dev dependency
    already owns the primary declaration and the request is non-local. -/
def mirror (declared dev localDep : Bool) (spec old : String) : Except String Bool :=
  if !declared then .ok false
  else if !dev || localDep then .ok true
  else (SemVer.Range.checkedIntersection spec old).map (!·)

def replace (pkg : Json) (name spec : String) (kind : Option Dependencies.SaveType)
    (localDep : Bool) : Except String Json := do
  let value := Json.str spec
  if let some k := kind then
    let next := Dependencies.set pkg k name value
    if k == .prod then return Dependencies.dropEntry next "optionalDependencies" name
    return next
  let mut next := pkg
  let dev := Dependencies.present pkg .dev name
  if Dependencies.present pkg .prod name then next := Dependencies.set next .prod name value
  if dev then next := Dependencies.set next .dev name value
  for k in [Dependencies.SaveType.peer, .optional] do
    if ← mirror (Dependencies.present pkg k name) dev localDep spec ((pkg.get k.field).text name) then
      next := Dependencies.set next k name value
  return next

def pinnedBy (spec : String) (exact : SemVer.Range) :=
  (SemVer.Range.parse spec).any (·.subset exact)

def pinned (t : Tree) (n : Node) : Bool := Id.run do
  let some exact := SemVer.Range.parse n.version | return false
  return (t.edgesIn n.location).any fun e =>
    pinnedBy e.spec exact

def updated (t : Tree) (change : Requests.Change) : List EdgeId := Id.run do
  if !change.updateAll && change.update.isEmpty then return []
  return t.all.flatMap fun n =>
    if !n.isRoot && n.resolveParent == some "" &&
        (change.updateAll || change.update.contains n.name) && !pinned t n then
      (t.edgesIn n.location).map fun e => (e.src, n.name)
    else []

structure Changes where
  tree : Tree
  edited : List String := []
  invalidComparator : Option String := none

/-- Only refresh declarations on the package manifests selected for saving.
    Preserve the solver's peer, optional and development flags. -/
def adjust (t : Tree) (change : Requests.Change) (explicit : List EdgeId)
    (patches : Patches.Plan) (pre : String) : Except Graph.Error Changes := do
  let mut docs : Graph.Map Json := {}
  let mut edited := if change.remove.isEmpty then [] else (change.select t).1.targets
  let requests := (if change.updateAll then [] else explicit) ++ updated t change
  for (loc, name) in requests do
    let some parent := t.node? loc | continue
    if !parent.isTop then continue
    let some e := edge? t loc name | continue
    let some child := e.dest.bind t.node? | continue
    let req ← (Spec.resolve ⟨parent.realpath, t.opts.home⟩ name e.spec).mapError (fun e => ⟨e.code,e.message⟩)
    let spec := specification pre parent child e req
    let pkg := docs[loc]?.getD parent.pkg
    let localDep := req.type == "file" || req.type == "directory"
    match replace pkg name spec change.saveType localDep with
    | .error bad => return {tree := t, invalidComparator := some bad}
    | .ok doc => docs := docs.insert loc doc
    edited := loc :: edited
  edited := (edited ++ explicit.map Prod.fst).eraseDups
  if edited.isEmpty then return {tree := t}
  let records := t.all.map fun n =>
    let pkg := docs[n.location]?.getD n.pkg
    {n with pkg := if n.isRoot then patches.applyRoot pkg else pkg}
  let tree ← Mutation.reconnect t records edited
  return {tree := {tree with flags := t.flags}, edited}

def Changes.names (c : Changes) : List String :=
  c.edited.flatMap fun loc =>
    match c.tree.node? loc with
    | some n => Update.dependencyNames n.pkg
    | none => []

/-- Project only the dependency groups. Unrelated fields keep the
    original document's order, including when an edit affects a peer. -/
def manifestGroups (original pkg : Json) (groups : List (String × Json.Fields)) : Json := Id.run do
  let mut result := original
  let optional := pkg.get "optionalDependencies"
  for (key,entries) in groups do
    let fields := if key == "dependencies" then
        DependencyGroups.withoutOptional optional.fields entries
      else entries
    result := result.assign key (if fields.isEmpty then none else some (Json.object fields))
  result := .obj (DependencyGroups.restore (original.get "dependencies").fields
    (original.get "peerDependencies").fields result.fields)
  for field in ["bundleDependencies", "patchedDependencies"] do
    result := result.assign field (pkg.get? field)
  return result

def manifest (original pkg : Json) : Json :=
  manifestGroups original pkg (Update.depTypes.map fun key =>
    (key,Update.sorted (Update.entries (pkg.get key))))

def rankedGroups (table : NameOrder.Table) (pkg : Json) : Option (List (String × Json.Fields)) :=
  Update.depTypes.mapM fun key => do
    let fields ← NameOrder.sortBy? (some table) (Update.entries (pkg.get key)) Prod.fst
    return (key,fields)

/-- Do not propose a file if the table is absent or incomplete for
    names that need locale data. -/
def checkedManifest (order : Option NameOrder.Table) (original pkg : Json) : Option Json :=
  match order with
  | none =>
    if NameOrder.printable (Update.dependencyNames pkg) then some (manifest original pkg) else none
  | some table => (rankedGroups table pkg).map (manifestGroups original pkg)

def layoutFor (s : Lockfile.State) (root : Option String) :=
  match root with
  | none => s
  | some raw => {s with layout := some (Package.layout raw)}

def hidden (s : Lockfile.State) : Lockfile.State :=
  {s with options.hidden := true, version := .num 3}

end Vnpm.Install.Save
