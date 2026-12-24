import Vnpm.Runtime.LinkedFiles
import Vnpm.Lifecycle.LinkedBuild

namespace Vnpm.Runtime.Linked

open CLI Config Graph Install.Isolated

structure Built where
  failed : Locations
  cache : Layout
  logical : Tree

/-- The build uses the isolated node proxies. Identity, old lockfile
    authority and optional branch closure remain on the logical tree. -/
def build (s : Reify.Scheduled) (tx : Transaction.Session) (l : Layout) (p : Plan)
    (todo retained : List (Task l)) (staged : Reify.Staged) :
    IO (Except Result Built) := do
  let cfg := s.ctx.cfg
  let tree := l.view.tree
  let opts := s.ctx.access.build cfg
  let writes := ((todo ++ retained).map (·.item)).filter (active staged)
  if opts.ignore && !opts.bins then return .ok ⟨staged.failed,l,tree⟩
  let idx := Lifecycle.ScriptIdentity.linkIndex tree
  let mut rows := #[]
  let mut nodes := tree.nodes
  let mut logical := tree.nodes
  for entry in p.changes ++ p.retainedLinks do
    if !active staged entry then continue
    let physical ← match l.node entry with
      | .error e => return .error (← Reify.diagnostic s.ctx e)
      | .ok node => pure node
    let some origin := tree.node? entry.origin |
      return .error (commandError cfg "EINVALIDTREE" ("Missing build origin " ++ entry.origin))
    let src := Lifecycle.ScriptIdentity.subject tree idx origin
    let store := entry.kind == .store || (entry.kind == .link && !l.view.isMember entry.origin)
    let scripts := if entry.kind == .store then
        match staged.packages[entry.origin]? with
        | some data => (Package.Normalize.common data.pkg).get "scripts"
        | none => origin.pkg.get "scripts"
      else origin.pkg.get "scripts"
    let item := Lifecycle.LinkedBuild.buildItem src origin physical entry store scripts
    -- Skip the duplicate hydration of a link to a store package.
    let target ← if item.storeLink then pure item.target
      else BuildScripts.hydrate item.target physical.path false
    if !item.storeLink then
      let updated := Lifecycle.Build.remember origin (target.pkg.get "scripts")
      nodes := nodes.insert entry.origin updated
      -- The isolated proxy shallow-copies the manifest. A generated
      -- default mutates an existing scripts object on a local directory,
      -- while newly assigned objects remain private to the proxy.
      if !store && Lifecycle.LinkedBuild.sharesScripts origin then
        logical := logical.insert entry.origin updated
    rows := rows.push (entry.kind,{item with target})
  let (deps,links) := Lifecycle.LinkedBuild.split rows.toList
  let deps ← if Lifecycle.LinkedBuild.includeRoot opts tree.opts.global then do
      let some root := tree.node? "" |
        return .error (commandError cfg "EINVALIDTREE" "Missing project root")
      let target ← BuildScripts.hydrate {root with resolved := "", integrity := ""} root.path false
      pure (Lifecycle.Build.item tree idx opts root target :: deps)
    else pure deps
  let failed ← IO.mkRef staged.failed
  let linkBins := fun (batch : List Node) => do
    let selected := Std.HashSet.ofList (batch.map (·.location))
    let drop ← failed.get
    buildBins tx l (writes.filter fun e => selected.contains e.path &&
      !drop.contains e.origin && !drop.contains e.owner)
  let builder : BuildScripts.Builder := {
    loaded := s.ctx.loaded, session := s.ctx.scripts, tree
    failed,optional := true,isolated := true,linkBins,observer := s.ctx.observer.build}
  if let some err ← BuildScripts.executeParts builder opts deps links then return .error err
  let drop ← failed.get
  -- All removal targets were already authorized as physical slots.
  for task in todo ++ retained do
    let e := task.item
    if active staged e && (drop.contains e.origin || drop.contains e.owner) then tx.retire e.path
  return .ok ⟨drop,{l with view.tree := {l.view.tree with nodes, appendState := none}},{tree with nodes := logical, appendState := none}⟩

end Vnpm.Runtime.Linked
