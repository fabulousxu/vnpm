import Vnpm.Install.Materialize
import Vnpm.Runtime.Unpack

namespace Vnpm.Runtime.Reify

open Graph Config CLI Install

def link (target : String) (path : System.FilePath) : IO Unit := do
  if target.isEmpty || target.contains '\x00' then throw (IO.userError "Invalid link target")
  let result ← IO.Process.output {
    cmd := "/usr/bin/ln", args := #["-sT", "--", target, path.toString], inheritEnv := false}
  if result.exitCode != 0 then throw (IO.userError result.stderr)

def prepareLink (tx : Transaction.Session) (tree : Tree) (node : Node) : IO String := do
  let path ← tx.fresh
  link (Materialize.linkTarget tree node) (tx.root / path)
  return path

def retireBins (tx : Transaction.Session) (actual : Tree) (n : Node) : IO Unit := do
  for (file, _) in Install.Command.binFiles actual n do
    let dir := Config.Path.parent file
    let some base := Install.Command.binRoot actual n | continue
    if dir != base then throw (IO.userError "Invalid bin directory")
    let rel := Path.relative actual.opts.root file
    tx.retire rel

abbrev Staged := Graph.Map Unpack.Unpacked

def prepareFiles (s : Scheduled) (tx : Transaction.Session) (todo : List Materialize.Task) :
    Unpack.Run (Staged × String) := do
  let mask ← Extract.processMask
  let mut staged := ({} : Staged)
  let mut notes := ""
  for task in todo do
    let some node := task.edit.desired? | continue
    if node.isLink then continue
    let data ← Unpack.stage s tx node mask
    staged := staged.insert task.location data
    notes := notes ++ data.notice
  return (staged, notes)

def applyTasks (s : Scheduled) (tx : Transaction.Session) (todo : List Materialize.Task)
    (staged : Staged) : IO Unit := do
  for task in todo do
    match task.edit with
    | .change old _ | .remove old => retireBins tx s.actual old
    | .add _ => pure ()
    match task.edit.desired? with
    | none => tx.retire task.location
    | some node =>
      let path ← if node.isLink then prepareLink tx s.tree node
        else match staged[task.location]? with
        | some data => pure data.staged
        | none => throw (IO.userError "Missing staged package")
      tx.publish path task.location
  if Materialize.cleanStore s.ctx.cfg s.ctx.change then tx.retire "node_modules/.store"

def preflight (s : Scheduled) (todo : List Materialize.Task) : Except Graph.Error Unit := do
  let cfg := s.ctx.cfg
  let scripts := !(cfg.flag "ignore-scripts")
  if let some root := s.tree.node? "" then
    if scripts && Materialize.rootHooks s.ctx.cmd s.ctx.change root.pkg then
      throw ⟨"ENOTSUP", "vnpm does not yet execute root install hooks"⟩
  for task in todo do
    let some node := task.edit.desired? | continue
    if s.solution.patches.byLocation.contains node.location then
      throw ⟨"ENOTSUP", "vnpm does not yet apply patches to dependencies"⟩
    if scripts && Materialize.hasHooks node.pkg ["preinstall","prepare","install","postinstall"] then
      throw ⟨"ENOTSUP", "vnpm does not yet execute dependency install hooks"⟩
    if cfg.flag "bin-links" && !(Package.bins node.pkg).isEmpty then
      throw ⟨"ENOTSUP", "vnpm does not yet link executables"⟩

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
  let job ← match publication s snap s.tree modules with
    | .error e => return attach (← diagnostic s.ctx e) s.messages
    | .ok job => pure job
  let updated := {s with messages := s.messages ++ job.messages}
  let report ← finish updated job.tree
  if report.exitCode != 0 then return report
  try
    return ← Transaction.withSession snap.root fun tx => do
      let (staged, notices) ← match ← (prepareFiles s tx todo).run with
        | .error e => return attach e s.messages
        | .ok data => pure data
      snap.check
      clean tx s.cleanup
      applyTasks s tx todo staged
      tx.write job.writes
      return {report with stderr := report.stderr ++ notices}
  catch error => return attach (commandError cfg "EINSTALL" error.toString) updated.messages

end Vnpm.Runtime.Reify
