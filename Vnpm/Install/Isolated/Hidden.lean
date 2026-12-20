import Vnpm.Install.Isolated.Plan
import Vnpm.Lockfile.Rebuild

namespace Vnpm.Install.Isolated

open Graph Lockfile Config

/-- The hidden cache belongs to the isolated tree. Its proxy nodes copy
    the manifest, but not the logical node's separate lockfile integrity. -/
def entry (l : Layout) (n : Node) (e : Item) (omitResolved : Bool) : Json := Id.run do
  if let some target := e.target then
    return .obj [("resolved",.str target),("link",.bool true)]
  let member := e.kind == .member
  let pkg := if e.kind == .bundled then n.pkg else n.pkg.erase "bundleDependencies"
  let mut out := copyMeta pkg (.obj [])
  let name := n.packageName
  if !name.isEmpty && (name != e.name || Workspaces.folderName e.path != name) then
    out := out.set "name" (.str name)
  if member && Package.Update.truthy (pkg.get "devDependencies") then
    out := out.set "devDependencies" (pkg.get "devDependencies")
  out := Rebuild.mark out "inBundle" (e.kind == .bundled)
  out := Rebuild.mark out "optional" e.optional
  out := Rebuild.mark out "hasInstallScript" (Rebuild.script pkg)
  if !member then
    if let some patch := l.view.opts.patches.byLocation[n.location]? then out := out.set "patched" patch.json
  let t := l.view.tree
  let resolved := portable t.opts.root t.opts.home (Path.absolute t.opts.root e.path) e.resolved
  if !resolved.isEmpty && !(omitResolved && !member && Rebuild.registryDependency t n.location) then
    out := out.set "resolved" (.str resolved)
  return out

def hiddenRecords (l : Layout) (omitResolved : Bool) : Except Graph.Error Json := do
  let mut rows := #[]
  for e in l.all do
    if e.kind == .undeclared then continue
    let some n := l.view.tree.node? e.origin | throw ⟨"EINVALIDTREE","Missing hidden package"⟩
    if e.kind == .store then
      let some key := l.keys[e.origin]? | throw ⟨"EINVALIDTREE","Missing hidden store key"⟩
      rows := rows.push (base key, .obj [])
    rows := rows.push (e.path,entry l n e omitResolved)
  for loc in l.view.members do
    let some n := l.view.tree.node? loc | throw ⟨"EINVALIDTREE","Missing workspace directory"⟩
    let e : Item := {kind := .member,origin := loc,path := loc,name := package n,resolved := n.resolved}
    rows := rows.push (loc,entry l n e omitResolved)
  return Json.object rows.toList

def hidden (l : Layout) (omitResolved : Bool) : Except Graph.Error String := do
  let packages ← hiddenRecords l omitResolved
  let state ← (Lockfile.load {hidden := true} {data := .obj [("packages",packages)]}).mapError
    (fun e => ⟨e.code,e.message⟩)
  return stringify state

end Vnpm.Install.Isolated
