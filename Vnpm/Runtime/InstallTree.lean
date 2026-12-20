import Vnpm.Install.Materialize
import Vnpm.Runtime.Unpack
import Vnpm.Runtime.BinLinks
import Vnpm.Runtime.Retention
import Vnpm.Runtime.PatchApply

namespace Vnpm.Runtime.Reify

open Graph Config CLI Install

def prepareLink (tx : Transaction.Session) (tree : Tree) (node : Node) : IO String := do
  let path ← tx.fresh
  symlink (Materialize.linkTarget tree node) (tx.root / path)
  return path

def retireBins (tx : Transaction.Session) (actual : Tree) (n : Node) : IO Unit := do
  for (file, _) in Install.Command.binFiles actual n do
    let dir := Config.Path.parent file
    let some base := Install.Command.binRoot actual n | continue
    if dir != base then throw (IO.userError "Invalid bin directory")
    let rel := Path.relative actual.opts.root file
    if (← Transaction.parents tx.root rel) && (← Transaction.kind (tx.root / rel)) == some .dir then
      throw (IO.userError s!"Refusing to retire a directory as a bin: {rel}")
    tx.retire rel

structure Staged where
  packages : Graph.Map Unpack.Unpacked := {}
  notes : String := ""
  failed : Locations := {}
  unpatched : Locations := {}

def deprecated (cfg : Layers) (n : Node) : String :=
  let message := n.pkg.get "deprecated"
  let name := if n.packageName.isEmpty then n.name else n.packageName
  if Package.Update.truthy message then
    Install.Command.warning cfg "deprecated" (name ++ "@" ++ n.version ++ ": " ++ Inspect.asString message)
  else ""

def prepareFiles (s : Scheduled) (tx : Transaction.Session) : ExceptT Result IO Staged := do
  let cfg := s.ctx.cfg
  let mask ← Extract.processMask
  let mut state : Staged := {}
  -- Arborist starts fetches during depth-first descent. Publication uses
  -- the separately validated task list in parent-before-child order.
  for node in RegistrySource.queue s.tree s.plan do
    let warning := deprecated s.ctx.cfg node
    if node.isLink then
      state := {state with notes := state.notes ++ warning}
      continue
    match ← (Unpack.stage s tx node mask).run with
    | .ok data =>
      state := {state with packages := state.packages.insert node.location data
                           notes := state.notes ++ data.notice}
      if let some patch := s.solution.patches.byLocation[node.location]? then
        if let .error e ← PatchApply.confirm s.tree.opts.root patch then
          throw (attach (commandError cfg e.code e.message) state.notes)
        if let .error e ← (PatchApply.applyTo (tx.root / data.staged) patch.content).run then
          if cfg.read .cli "ignore-patch-failures" != some (.flag true) then
            throw (attach (e.render cfg) state.notes)
          if node.inStore then
            let msg := "Cannot skip the failed patch for " ++ node.name ++ " under install-strategy=linked. " ++
              "Fix the patch or install with a different strategy."
            throw (attach (commandError cfg "EPATCHFAILED" msg) state.notes)
          state := {state with unpatched := state.unpatched.insert node.location
                               notes := state.notes ++ PatchApply.ignored cfg node.name patch.path e.message}
      state := {state with notes := state.notes ++ warning}
    | .error e =>
      if e.code.isEmpty || e.code.startsWith "EPATCH" then throw (attach e.result state.notes)
      let some failed := Install.Retention.dropOnError s.tree state.failed node.location |
        throw (attach e.result state.notes)
      state := {state with failed, notes := state.notes ++ e.notice}
  return state

def applyTasks (s : Scheduled) (tx : Transaction.Session) (todo : List Materialize.Task)
    (staged : Staged) : IO Unit := do
  let retained := Install.Retention.children s.tree s.plan staged.failed
  -- A changed parent can contain another changed dependency. Secure all
  -- unchanged islands before replacing even the outermost package.
  let mut saved : Graph.Map Runtime.Retention.Saved := {}
  for task in todo.reverse do
    if staged.failed.contains task.location then continue
    let some children := retained[task.location]? | continue
    saved := saved.insert task.location (← Runtime.Retention.hold tx s.tree children)
  for task in todo do
    if staged.failed.contains task.location then continue
    match task.edit with
    | .change old _ | .remove old => retireBins tx s.actual old
    | .add _ => pure ()
    match task.edit.desired? with
    | none => tx.retire task.location
    | some node =>
      let path ← if node.isLink then prepareLink tx s.tree node
        else match staged.packages[task.location]? with
        | some data => pure data.staged
        | none => throw (IO.userError "Missing staged package")
      tx.publish path task.location
      Runtime.Retention.restore tx (saved[task.location]?.getD #[])
  for n in Install.Retention.roots s.tree staged.failed do
    if let some prior := s.actual.node? n.location then retireBins tx s.actual prior
    tx.retire n.location
  if Materialize.cleanStore s.ctx.cfg s.ctx.change then tx.retire "node_modules/.store"

def preflight (s : Scheduled) (todo : List Materialize.Task) : Except Graph.Error Unit := do
  let cfg := s.ctx.cfg
  let scripts := !(cfg.flag "ignore-scripts")
  if let some root := s.tree.node? "" then
    if scripts && Materialize.rootHooks s.ctx.cmd s.ctx.change root.pkg then
      throw ⟨"ENOTSUP", "vnpm does not yet execute root install hooks"⟩
  for task in todo do
    let some node := task.edit.desired? | continue
    if scripts && Materialize.hasHooks node.pkg ["preinstall","prepare","install","postinstall"] then
      throw ⟨"ENOTSUP", "vnpm does not yet execute dependency install hooks"⟩

def installTree (s : Scheduled) (snap : Snapshot) : IO Result := do
  let cfg := s.ctx.cfg
  let planned : Except Graph.Error (List Materialize.Task) := do
    let prune ← pruneTargets s s.tree
    let trash := prune.toArray.map (fun n => Install.Diff.Change.mk (.remove n) "")
    Materialize.tasks {s.plan with changes := s.plan.changes ++ trash}
  let todo ← match planned with
    | .error e => return attach (← diagnostic s.ctx e) s.messages
    | .ok todo => pure todo
  if let .error e := preflight s todo then return attach (← diagnostic s.ctx e) s.messages
  let modules := (← Transaction.kind (snap.root / "node_modules")) == some .dir ||
    Materialize.createsModules todo
  try
    return ← Transaction.withSession snap.root fun tx => do
      let staged ← match ← (prepareFiles s tx).run with
        | .error e => return attach e s.messages
        | .ok data => pure data
      let build := todo.filterMap (·.edit.desired?)
      let bins := if cfg.flag "bin-links" then build.filter (!staged.failed.contains ·.location) else []
      let patches := Resolver.Patches.dropRecords s.solution.patches.byLocation staged.unpatched.toList
      let s := {s with plan.ignored := s.plan.ignored.union staged.failed, messages := s.messages ++ staged.notes
                       solution.patches.byLocation := patches}
      let job ← match publication s snap (BinLinks.normalize s.tree bins) modules with
        | .error e => return attach (← diagnostic s.ctx e) s.messages
        | .ok job => pure job
      let report ← finish {s with messages := s.messages ++ job.messages} job.tree
      if report.exitCode != 0 then return report
      snap.check
      clean tx s.cleanup
      applyTasks s tx todo staged
      Executables.build tx s.tree bins
      tx.write job.writes
      return report
  catch error => return attach (commandError cfg "EINSTALL" error.toString) s.messages

end Vnpm.Runtime.Reify
