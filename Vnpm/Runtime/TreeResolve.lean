import Vnpm.Arborist.Plan
import Vnpm.Registry.FetchLog
import Vnpm.Arborist.Printable
import Vnpm.Arborist.AuditError
import Vnpm.Runtime.TreeSave
import Vnpm.Runtime.Reify

namespace Vnpm.Runtime.TreeResolve

open Vnpm.Arborist

def listener (l : TreeLog.Listener) : Registry.FetchLog.Event → IO Unit
  | .http text => l.message .http text
  | .notice text => l.message .notice text
  | .warning text => l.message .warn text
  | .detail text => l.message .silly text

/-- Use the same solver and provider as npm install. Requests are independent
    in the Arborist API, so one invocation can add, remove and update. -/
def prepare (l : TreeLog.Listener) (ctx : Config.Context) (cmd : Command) (lock : Lockfile.Options) :
    IO (Except Graph.Error Reify.Context) := do
  let o := l.opts
  let change ← match Plan.change o with
    | .error e => return .error e
    | .ok c => pure c
  let command := if cmd == .prune then "prune" else if cmd == .audit then "audit" else "install"
  let some doc := CLI.lookupDoc? "" command | return .error ⟨"", "Missing command " ++ command⟩
  let loaded := Plan.loaded ctx (Plan.executionOptions o)
  if cmd != .ideal && loaded.config.flag "audit" then
    if let .error e := AuditClient.endpoint loaded.config (o.arb.get? "auditRegistry") then return .error e
  let opts := Plan.input ctx.home o lock
  let result ← Reify.context loaded doc change opts (← IO.monoMsNow) none (Plan.save o)
  match result with
  | .error e => return .error ⟨e.errorCode, e.stderr.trimAscii.toString⟩
  | .ok job =>
    let report := if l.wants .warn then some (listener l) else none
    let client := {job.session.client with profile := .arborist (o.arb.text "cache"), report}
    let settings := {job.settings with
      prune := cmd == .prune || Plan.enabled (o.arb.get "prune")
      follow := o.flag "follow"
      workspacePaths := cmd != .ideal && job.settings.workspacePaths}
    let caller := Script.Caller.direct (fun line => l.message .notice ("run " ++ Config.redact line))
    return .ok {job with session.client := client, settings, scripts.caller := caller}

structure Prior where
  project : Option String
  yarn : Option String

def snapshot (o : Options) (root : String) : IO (Option Prior) := do
  if !o.flag "save" || o.flag "global" then return none
  let dir := System.FilePath.mk root
  Transaction.requireRoot dir
  return some ⟨← TreeSave.prior dir "package-lock.json", ← TreeSave.prior dir "yarn.lock"⟩

def projectLock (sol : Resolve.Solution) (tree : Graph.Tree) (omitResolved : Bool) :
    Except Graph.Error Lockfile.State :=
  let original := if Resolver.Inflate.needed sol.state && sol.state.options.requested.isNone &&
      !sol.state.options.hidden then some (.num Lockfile.defaultVersion) else sol.state.originalVersion
  Lockfile.Rebuild.rebuild {sol.state with options.hidden := false, originalVersion := original}
    {tree, patches := sol.patches, inert := sol.result.inert, extensions := sol.extensionHash,
     moduleHash := sol.moduleHash, omitResolved}

def save (l : TreeLog.Listener) (cwd : String) (prior : Prior) (sol : Resolve.Solution)
    (tree : Graph.Tree) : IO Unit := do
  let root := System.FilePath.mk tree.opts.root
  Transaction.requireRoot root
  let state ← match projectLock sol tree (l.opts.flag "omitLockfileRegistryResolved") with
    | .error e => throw (IO.userError e.message)
    | .ok s => pure s
  let expected := prior.project
  unless (← TreeSave.prior root "package-lock.json") == expected do
    throw (IO.userError "Project lock changed")
  let notes ← savePackageLock tree.opts.root cwd state expected
  for note in notes do l.message .warn ("shrinkwrap " ++ note)
  TreeSave.writeYarn root ⟨state,[.project],expected,none,prior.yarn⟩ tree

def printTree (l : TreeLog.Listener) (tree : Graph.Tree) : IO Unit := do
  if l.wants .info then
    match Printable.tree tree with
    | .error msg => throw (IO.userError msg)
    | .ok text => l.message .info text

def notes (l : TreeLog.Listener) (entries : Resolve.Notes) : IO Unit := do
  for (name, text) in entries do l.message .warn (name ++ " " ++ text)

def requiredBy : Resolver.Ideal.Error → Option String
  | .package f => f.node.bind (·.requiredBy)
  | _ => none

def safeDetail (d : Registry.Pick.Detail) : Registry.Pick.Detail :=
  {d with name := AuditError.literal d.name, wanted := Config.redact d.wanted
          versions := d.versions.map Config.redact, tags := d.tags.map (AuditError.safeBody 16)
          defaultTag := Config.redact d.defaultTag}

def failure (m : TreeLog.Monitor) (session : Manifests.Session) (cause : Resolver.Ideal.Error) :
    IO (Graph.Error × Log.Context) := do
  let e := cause.reason
  let diag ← session.diagnostic? e
  let selection := (diag.bind (·.selection)).map safeDetail
  let message := if selection.isSome then
      String.intercalate "\n" ((e.message.splitOn "\n").map AuditError.literal)
    else e.message
  return (⟨e.code,message⟩, {requiredBy := requiredBy cause, invalid := ← m.invalid.get, selection})

def ideal (l : TreeLog.Listener) (ctx : Config.Context) (lock : Lockfile.Options)
    (start script : Nat) : IO UInt32 := do
  let job ← match ← prepare l ctx .ideal lock with
    | .error e => return ← l.fail start e
    | .ok job => pure job
  let prior ← snapshot l.opts job.config.graph.root
  let session := job.session
  let m ← TreeLog.monitor l
  m.start "idealTree"
  if let .error e := IdealInput.validate job.config job.change then
    let status ← l.fail start e
    m.report
    return status
  let solved ← Resolve.run job.config job.settings session.fetch ⟨ctx.cwd,ctx.home⟩ job.change {}
    session.prefetch (l.opts.flag "allowUnusedPatches") (notify := m.observe)
  m.stop "idealTree"
  match solved with
  | .error failure =>
    let (reason,extra) ← TreeResolve.failure m job.session failure.rejection.error
    let status ← l.fail start reason true extra
    m.report
    return status
  | .ok sol =>
    unless (← m.active.get).isEmpty do
      m.report
      throw (IO.userError "Unfinished ideal tree operation")
    notes l sol.after
    let tree := sol.result.tree
    let elapsed ← l.timer (l.opts.timer "script") script
    try
      printTree l tree
      if l.opts.flag "global" && l.opts.flag "save" then
        return ← l.fail start ⟨"ERR_INVALID_ARG_TYPE", "Global trees have no lock metadata to save"⟩ false
      if let some original := prior then save l ctx.cwd original sol tree
      l.finish start (Plan.resolved tree elapsed)
    catch err => l.fail start ⟨"",err.toString⟩ false

end Vnpm.Runtime.TreeResolve
