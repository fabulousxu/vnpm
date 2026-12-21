import Vnpm.Arborist.AuditReport
import Vnpm.Runtime.TreeReify

namespace Vnpm.Runtime.TreeAudit

open Vnpm.Arborist Vnpm.Audit

structure Problem where
  reason : Graph.Error
  extra : Log.Context := {}

abbrev Work := ExceptT Problem IO

def check (answer : Except Graph.Error α) : Work α :=
  ExceptT.mk (pure (answer.mapError fun e => {reason := e}))

structure Inventory where
  tree : Graph.Tree
  ideal : Option Resolve.Solution := none

def inventory (m : TreeLog.Monitor) (job : Reify.Context) : Work Inventory := do
  if job.config.useLock then return {tree := ← check (← loadVirtual job.config.graph job.config.lock)}
  -- The no-lock branch performs a real ideal resolution. It does not
  -- publish a lock, unpack archives or run any dependency build hooks.
  let ctx := job.loaded.ctx
  m.start "idealTree"
  check (IdealInput.validate job.config job.change)
  let solved ← Resolve.run job.config job.settings job.session.fetch ⟨ctx.cwd,ctx.home⟩ job.change {}
    job.session.prefetch (m.listener.opts.flag "allowUnusedPatches") (notify := m.observe)
  m.stop "idealTree"
  match solved with
  | .error failure =>
    let cause := failure.rejection.error
    throw {reason := cause.reason, extra := {
      requiredBy := TreeResolve.requiredBy cause, invalid := ← m.invalid.get}}
  | .ok sol =>
    TreeResolve.notes m.listener sol.after
    return ⟨sol.result.tree,some sol⟩

structure Review where
  scope : Bulk.Scope
  analysis : Analysis
  failure : Option AuditClient.Failure := none
  ideal : Option Resolve.Solution := none

/-- Check the entire response before scheduling the first metadata
    request. Even a mixed report cannot introduce a new package. -/
def inScope (groups : Bulk.Groups) (entries : Json.Fields) : Bool :=
  entries.all fun (name,_) => (AuditGraph.requested groups name).isSome

def checkScope (scope : Bulk.Scope) (entries : Json.Fields) : Except Graph.Error Json.Fields :=
  if inScope (Bulk.index scope) entries then .ok entries
  else .error ⟨"EAUDIT","Refusing a package outside the audit request"⟩

def review (m : TreeLog.Monitor) (job : Reify.Context) : Work Review := do
  let ⟨tree,ideal⟩ ← inventory m job
  TreeResolve.notes m.listener (job.change.select tree).2
  let cfg := job.cfg
  let scope ← check (AuditReport.scope tree job.change.workspaces cfg)
  let enabled := cfg.flag "audit"
  let dest ← if enabled then check (AuditClient.endpoint cfg (m.listener.opts.arb.get? "auditRegistry"))
    else pure cfg
  let client := job.session.client
  let ((answer,_),active) ← AuditClient.observed job.loaded.ctx.nodeExe {client with cfg := dest} scope
    (some (TreeReify.auditObserver m)) enabled
  match answer with
  | .error failure =>
    -- An unavailable endpoint is recorded on the report. The standalone
    -- diagnostic does not apply npm's exit-code or audit-level policy.
    return {scope,ideal,analysis := {},failure := some failure}
  | .ok data =>
    if !active then return {scope,ideal,analysis := {}}
    let entries ← match AuditReport.entries data with
      | .error issue =>
        if let some name := issue.started then
          m.start ("metavuln:calculate:" ++ AuditGraph.labelKey (AuditGraph.key name .null))
        throw {reason := ⟨"",AuditError.literal issue.message⟩, extra.exception := some "TypeError"}
      | .ok entries => pure entries
    let entries ← check (checkScope scope entries)
    let docs := (← job.session.journal.get).documents
    let operation := AuditGraph.evaluate client scope entries docs (some (TreeReify.auditObserver m))
    let (result,_) ← operation.run.run {}
    let (analysis,documents) ← match result with
      | .error err => throw {reason := ⟨err.errorCode,err.stderr.trimAscii.toString⟩}
      | .ok out => pure out
    job.session.journal.modify (fun j => {j with documents})
    m.stop "auditReport:init"
    return {scope,ideal,analysis}

def report (l : TreeLog.Listener) (items : List Evidence) : IO Unit := do
  if l.wants .info then
    for line in AuditReport.lines items do
      l.emit .info (fun color => AuditReport.render color line)

def detached (ideal : Graph.Tree) (n : Graph.Node) : Graph.Node :=
  if Repair.live ideal n then n else {n with location := ""}

def display (dry : Bool) (ideal : Graph.Tree) (before after : Analysis) : List Evidence :=
  if dry then before.items.map fun e => {e with nodes := e.nodes.map (detached ideal)}
  else after.items

def configure (job : Reify.Context) (result : Review) (plan : Repair.Plan) : Reify.Context :=
  {job with prior := some result.analysis, session.avoid := plan.avoid
            settings.vulnerable := result.analysis.vulnerable, settings.replacements := plan.edits
            audited := some result.scope.tree, ideal := result.ideal}

/-- Check the whole second response before looking up any packages.
    An unexpected package cannot participate in a fix or extend a request. -/
def verify (scope : Bulk.Scope) (body : Json) : Except Graph.Error Json.Fields := do
  let entries ← (AuditReport.entries body).mapError (fun issue =>
    ⟨"EAUDITTYPE",AuditError.literal issue.message⟩)
  checkScope scope entries

def repairObserver (t : TreeReify.Trace) (plan : Repair.Plan) (job : Reify.Context)
    (latest : IO.Ref Analysis) : Reify.Observer :=
  let observer := t.observer false
  {observer with
    audit.enabled := job.cfg.flag "audit"
    audit.analyzed := latest.set
    audit.verify := some verify
    notify := fun ev => do
      observer.notify ev
      if let .start .requests := ev then TreeResolve.notes t.monitor.listener plan.warnings
    settled := fun outcome => do
      if job.ideal.isSome then t.resolved.set (some outcome)
      else observer.settled outcome}

/-- The audit command has its own final display, including when fixing.
    Retain the initial analysis only during a dry run. A failed second
    request cannot resurrect findings from the first report. -/
def repair (m : TreeLog.Monitor) (job : Reify.Context) (result : Review)
    (prior : Option Reify.Snapshot) (preview : Option TreeReify.Prior)
    (init script : Nat) : IO UInt32 := do
  let l := m.listener
  let plan ← match Repair.plan job.cfg result.scope.tree result.analysis with
    | .error msg => return ← l.fail init ⟨"EAUDIT",msg⟩
    | .ok plan => pure plan
  let t ← TreeReify.trace m
  let latest ← IO.mkRef ({} : Analysis)
  let job := configure job result plan
  let job := {job with observer := repairObserver t plan job latest}
  TreeReify.start m
  let (sol,done) ← match ← TreeReify.materialize t init job prior with
    | .error code => return code
    | .ok result => pure result
  let elapsed ← l.timer (l.opts.timer "script") script
  try
    TreeResolve.printTree l done.tree
    if !job.dry && !job.observer.audit.enabled then
      return ← l.fail init ⟨"", "Cannot read properties of null (reading 'values')"⟩ false
        {exception := some "TypeError"}
    report l (display job.dry done.tree result.analysis (← latest.get))
    if let some p := preview then
      let some snap := prior | throw (IO.userError "Missing preview snapshot")
      if let .error _ ← snap.check.toBaseIO then
        return ← l.fail init Reify.stale false
      TreeReify.savePreview l job.loaded.ctx.cwd p sol done.tree
    l.finish init (Plan.resolved done.tree elapsed)
  catch err => l.fail init ⟨"",err.toString⟩ false

def run (l : TreeLog.Listener) (ctx : Config.Context) (lock : Lockfile.Options)
    (init script : Nat) : IO UInt32 := do
  if l.opts.flag "global" then
    return ← l.fail init ⟨"EAUDITGLOBAL","`npm audit` does not support testing globals"⟩
  let job ← match ← TreeResolve.prepare l ctx .audit lock with
    | .error e => return ← l.fail init e
    | .ok job => pure job
  let fix := Plan.fix (l.opts.arb.get "fix")
  let prior ← if fix && (!job.dry || l.opts.flag "save") then do
      let .ok snapshot ← (Reify.capture job).toBaseIO |
        return ← l.fail init ⟨"EINSTALL","Could not snapshot the project before audit"⟩
      pure (some snapshot)
    else pure none
  let preview ← if fix then TreeReify.snapshot l.opts job.config.graph.root else pure none
  let m ← TreeLog.monitor l
  m.start "audit"
  let result ← match ← (review m job).run with
    | .error problem =>
      let status ← l.fail init problem.reason true problem.extra
      m.report
      return status
    | .ok result => pure result
  m.stop "audit"
  if fix then return ← repair m job result prior preview init script
  let elapsed ← l.timer (l.opts.timer "script") script
  report l result.analysis.items
  l.finish init (AuditReport.done elapsed)

end Vnpm.Runtime.TreeAudit
