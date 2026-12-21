import Vnpm.Arborist.Preview
import Vnpm.Arborist.AuditError
import Vnpm.Runtime.TreeResolve
import Vnpm.Runtime.TreeScripts
import Vnpm.Runtime.Retirement
import Vnpm.Runtime.ExecuteInstall

namespace Vnpm.Runtime.TreeReify

open Vnpm.Arborist

structure Prior where
  target : Save.Target
  expected : Option String
  yarn : Option String

def snapshot (o : Options) (root : String) : IO (Option Prior) := do
  let action := if o.name == "audit" then
      Preview.action (o.flag "dryRun") false (o.flag "save") (o.arb.text "installStrategy" == "linked")
    else Preview.decide o
  let .print (some target) := action | return none
  let path := System.FilePath.mk root
  Transaction.requireRoot path
  return some ⟨target, ← TreeSave.prior path target.file, ← TreeSave.prior path "yarn.lock"⟩

def savePreview (l : TreeLog.Listener) (cwd : String) (p : Prior) (sol : Resolve.Solution)
    (tree : Graph.Tree) : IO Unit := do
  let root := System.FilePath.mk tree.opts.root
  Transaction.requireRoot root
  let s := if p.target == .hidden then Install.Save.hidden sol.state else sol.state
  let state ← match Lockfile.Rebuild.rebuild s {
      tree, patches := sol.patches, inert := sol.result.inert, extensions := sol.extensionHash
      moduleHash := sol.moduleHash, omitResolved := l.opts.flag "omitLockfileRegistryResolved"} with
    | .error e => throw (IO.userError e.message)
    | .ok result => pure result
  unless state.options.filename == p.target.file do throw (IO.userError "Unexpected preview lock path")
  unless (← TreeSave.prior root p.target.file) == p.expected do throw (IO.userError "Preview lock changed")
  if ← Transaction.parents root p.target.file then
    let notes ← savePackageLock tree.opts.root cwd state p.expected
    for note in notes do l.message .warn ("shrinkwrap " ++ note)
  TreeSave.writeYarn root ⟨state, [p.target], none, none, p.yarn⟩ tree

def start (m : TreeLog.Monitor) : IO Unit := do
  m.start "reify"
  m.start "reify:loadTrees"

structure Trace where
  monitor : TreeLog.Monitor
  resolved : IO.Ref (Option (Except Resolve.Failure Resolve.Solution))
  unpackError : IO.Ref (Option HttpClient.PackageError)
  denied : IO.Ref (Option String)
  child : IO.Ref (Option TreeScripts.Problem)
  pending : InstallAudit.Queue

def trace (m : TreeLog.Monitor) : IO Trace := do
  return ⟨m, ← IO.mkRef none, ← IO.mkRef none, ← IO.mkRef none, ← IO.mkRef none, ← IO.mkRef .idle⟩

def auditObserver (m : TreeLog.Monitor) : AuditClient.Observer :=
  { start := m.start, stop := m.stop
    failure := fun err => do
      m.listener.emit .verbose (AuditError.describe err)
      if m.listener.wants .silly then m.listener.message .silly (AuditError.detail err)
    showData := fun title body =>
      m.listener.emit .silly (fun color =>
        let data := if title == "audit report" then AuditError.safeBody 32 body else body
        title ++ " " ++ Config.redact (Inspect.value (some data) color 10)) }

def Trace.observer (t : Trace) (pruning : Bool) : Reify.Observer :=
  let m := t.monitor
  {notify := m.observe, start := m.start, stop := m.stop
   build := TreeScripts.observer m t.denied t.child
   retiring := Retirement.plan m.listener
   audit := {target := m.listener.opts.arb.get? "auditRegistry", observer := some (auditObserver m)
             pending := some t.pending}
   recovered := fun cleanup restore => do
     m.listener.timing "reify:rollback:createSparse" cleanup
     m.listener.timing "reify:rollback:retireShallow" restore
   unpackFailure := fun e => t.unpackError.set (some e)
   running := fun n event script => m.listener.emit .info (TreeScripts.message n event script none)
   settled := fun result => do
     t.resolved.set (some result)
     if let .ok sol := result then
       TreeResolve.notes m.listener sol.after
       if pruning then start m}

def Trace.failed (t : Trace) (session : Manifests.Session) (init : Nat) (err : CLI.Result)
    (signaled := false) : IO UInt32 := do
  let m := t.monitor
  let l := m.listener
  let status ← match ← t.resolved.get with
    | some (.error failure) =>
      let (reason,extra) ← TreeResolve.failure m session failure.rejection.error
      l.fail init reason true extra
    | _ =>
      if err.errorCode == Reify.stale.code then l.fail init Reify.stale
      else if err.errorCode == "EAUDITTYPE" then
        l.fail init ⟨"",err.stderr⟩ true {exception := some "TypeError"}
      else if let some msg ← t.denied.get then
        l.fail init ⟨"ESTRICTALLOWSCRIPTS",Config.redact msg⟩
      else if let some error ← t.child.get then
        l.fail init ⟨"",error.message⟩ (!signaled) {script := error.fields}
      else match ← t.unpackError.get with
      | some issue =>
        if !issue.code.isEmpty && !issue.message.isEmpty then
          l.fail init ⟨issue.code,Config.redact issue.message⟩ true {mismatch := issue.mismatch}
        else l.fail init ⟨err.errorCode, err.stderr.trimAscii.toString⟩
      | none => l.fail init ⟨err.errorCode, err.stderr.trimAscii.toString⟩
  unless signaled do m.report
  return status

/-- For a signaled foreground dependency, complete rollback and the
    rejection diagnostic before re-raising. Project hooks after commit
    are outside the filesystem signal handler. -/
def execute (t : Trace) (init : Nat) (job : Reify.Context)
    (prior : Option Reify.Snapshot) : IO (Except UInt32 Reify.Completed) :=
  Script.withCleanup job.scripts fun scripts => do
    let outcome ← job.observer.audit.withJoin (Reify.reify {job with scripts} prior)
    match outcome with
    | .ok done =>
      let some (checked,notes) := (← t.pending.get).result | return .ok done
      return .ok {done with checked, messages := done.messages ++ notes}
    | .error err =>
      let pending ← match scripts.delayed with
        | some ref => ref.get
        | none => pure none
      return .error (← t.failed job.session init err pending.isSome)

def materialize (t : Trace) (init : Nat) (job : Reify.Context)
    (prior : Option Reify.Snapshot := none) :
    IO (Except UInt32 (Resolve.Solution × Reify.Completed)) := do
  let done ← match ← execute t init job prior with
    | .error code => return .error code
    | .ok result => pure result
  if let some e ← Reify.onChanges job done then return .error (← t.failed job.session init e)
  t.monitor.stop "reify"
  let some (.ok sol) ← t.resolved.get | throw (IO.userError "Missing solver result")
  return .ok (sol,done)

def display (l : TreeLog.Listener) (ctx : Config.Context) (init elapsed : Nat)
    (prior : Option Prior) (sol : Resolve.Solution) (done : Reify.Completed) : IO UInt32 := do
  TreeResolve.printTree l done.tree
  match Preview.decide l.opts with
  | .finish => pure ()
  | .missingDiff =>
    return ← l.fail init ⟨"", "Cannot read properties of null (reading 'location')"⟩ false
      {exception := some "TypeError"}
  | .print target =>
    for edit in Preview.visible done.plan do l.emit .info (Preview.display l.opts done.tree edit)
    if let some p := prior then
      unless target == some p.target do throw (IO.userError "Mismatched preview snapshot")
      savePreview l ctx.cwd p sol done.tree
  l.finish init (Plan.resolved done.tree elapsed)

/-- Use Arborist's reification boundary. The outer npm before/after install
    hooks and npm's summary do not belong to the independent driver. -/
def run (l : TreeLog.Listener) (ctx : Config.Context) (cmd : Command) (lock : Lockfile.Options)
    (init script : Nat) : IO UInt32 := do
  let job ← match ← TreeResolve.prepare l ctx cmd lock with
    | .error e => return ← l.fail init e
    | .ok job => pure job
  if job.cfg.isGlobal && job.cfg.flag "package-lock-only" then
    return ← l.fail init ⟨"ESHRINKWRAPGLOBAL", "cannot generate lockfile for global packages"⟩
  let prior ← snapshot l.opts job.config.graph.root
  let t ← trace (← TreeLog.monitor l)
  let job := {job with observer := t.observer (cmd == .prune)}
  if cmd != .prune then start t.monitor
  let (sol,done) ← match ← materialize t init job with
    | .error code => return code
    | .ok result => pure result
  let elapsed ← l.timer (l.opts.timer "script") script
  try display l ctx init elapsed prior sol done
  catch err => l.fail init ⟨"",err.toString⟩ false

end Vnpm.Runtime.TreeReify
