import Vnpm.Runtime.Linked
import Vnpm.Runtime.RootScripts
import Vnpm.Lifecycle.Implicit

namespace Vnpm.Runtime.Reify

open CLI

def stale : Graph.Error := ⟨"EAUDITSTALE","Project changed during audit"⟩

def reifyTree (ctx : Context) (prior : Option Snapshot := none) : IO Outcome := do
  let cfg := ctx.cfg
  let lockConflict := Install.Command.lockConflict cfg.isGlobal (cfg.flag "package-lock-only")
  if cfg.isGlobal then
    if let .error e := Global.validate ctx.change then return .error (commandError cfg e.code e.message)
    let preflight := ctx.access.preflight && cfg.flag "strict-allow-scripts"
    let root := ctx.config.graph.root
    try
      if preflight || ctx.dry then
        -- buildIdealTree parses update names before resolving the global
        -- root. Neither a strict preflight nor a dry run may create it.
        let initial := Install.Command.initial cfg ctx.cmd
        if let .error e := Resolver.Requests.validate ⟨root, ctx.config.graph.home⟩ ctx.change then
          return .error (attach (← diagnostic ctx e) initial)
        if let some path ← GlobalLayout.missingComponent root (ctx.dry || lockConflict) then
          return .error (attach (PackageError.statMissing cfg path) initial)
      if !ctx.dry && !lockConflict then GlobalLayout.prepare root (!preflight)
    catch e => return .error (commandError cfg "EINSTALL" e.toString)
  let snapshot ← if ctx.dry || lockConflict then pure none else do
    if let some snap := prior then
      match ← snap.check.toBaseIO with
      | .error _ => return .error (commandError cfg stale.code stale.message)
      | .ok _ => pure (some snap)
    else match ← (Reify.capture ctx).toBaseIO with
    | .error err => return .error (commandError cfg "EINSTALL" err.toString)
    | .ok snap => pure (some snap)
  let p ← match ← Reify.resolve ctx with
    | .error err => return .error err
    | .ok p => pure p
  -- The strict CLI preflight precedes Arborist's global lockfile rejection.
  if lockConflict then
    let e := Install.Command.globalLock
    return .error (attach (commandError cfg e.code e.message) p.messages)
  let (p,snapshot) ← match ← RootScripts.afterCleanup p snapshot with
    | .error err => return .error err
    | .ok prepared => pure prepared
  if !cfg.isGlobal && cfg.string "install-strategy" == "linked" then
    return ← Script.withCleanup ctx.scripts (reifying := true) fun scripts =>
      Linked.execute {p with ctx.scripts := scripts} snapshot
  let s ← match ← Reify.schedule p with
    | .error err => return .error err
    | .ok s => pure s
  if ctx.dry || cfg.flag "package-lock-only" then
    let result ← match ← BundlePlan.complete s with
      | .error err => return .error err
      | .ok r => pure r
    let s ← quick {s with plan := result.plan} result.inventory.tree
    if let some err ← ctx.observer.audit.blocked s.ctx.checked then return .error err
    match snapshot with
    | none => return Reify.finish s result.inventory.tree
    | some snap => return ← Reify.lockOnly s snap result.inventory.tree
  match snapshot with
  | none => return Reify.finish s p.tree
  | some snap =>
    Script.withCleanup ctx.scripts (reifying := true) fun scripts =>
      Reify.installTree {s with ctx.scripts := scripts} snap

/-- A save-time semver error leaves the materialized packages in place.
    All extraction, build and metadata I/O failures retain the normal
    rollback path. No caller can proceed to root hooks with an invalid save. -/
def concludeSave (cfg : Config.Layers) : Outcome → Outcome
  | .error e => .error e
  | .ok out =>
    match out.saveError with
    | some token => .error (attach (commandError cfg "" ("Invalid comparator: " ++ token)) out.messages)
    | none => .ok out

def reify (ctx : Context) (prior : Option Snapshot := none) : IO Outcome := do
  return concludeSave ctx.cfg (← reifyTree ctx prior)

def implicitPolicy (loaded : Loaded) (enabled := true) : IO (Except Result Lifecycle.Implicit.Snapshot) := do
  if !enabled || !Lifecycle.Reify.strict loaded.config then return .ok {}
  match ← Review.configure loaded with
  | .error e => return .error e
  | .ok policy =>
    Script.diagnostic (Review.warnings loaded.config policy)
    return .ok (Lifecycle.Implicit.snapshot true policy)

def configure (ctx : Context) : IO (Except Result Context) := do
  if !Lifecycle.Reify.regular ctx.cmd then return .ok ctx
  let policy ← match ← Review.configure ctx.loaded with
    | .error e => return .error e
    | .ok p => pure p
  Script.diagnostic (Review.warnings ctx.cfg policy)
  return .ok {ctx with access := Lifecycle.Reify.explicit ctx.cmd policy}

def onChanges (ctx : Context) (out : Completed) : IO (Option Result) := do
  let cfg := ctx.cfg
  let some root := out.tree.node? "" | return none
  let hooks := ctx.access.hooks ctx.dry cfg.isGlobal (cfg.flag "ignore-scripts")
    (!out.plan.changes.isEmpty) root.pkg
  for (event,cmd) in hooks do
    ctx.observer.running root event cmd
    let timer := "reify:run:" ++ event
    ctx.observer.start timer
    let result ← BuildScripts.executeHook ctx.loaded ctx.scripts root event cmd
    ctx.observer.stop timer
    if let some e := result.result cfg then
      ctx.observer.build.rejected root event cmd result false
      return some e
  return none

/-- A named npm link can require two separate reifications. Root hooks
    observe the committed tree. A failure after commit does not undo it. -/
def execute (ctx : Context) (prior : Option Snapshot := none) : IO Result := do
  let ctx ← match ← configure ctx with
    | .error e => return e
    | .ok ctx => pure ctx
  if let .error err ← RootScripts.run ctx .beforeResolve then return err
  let outcome ← reify ctx prior
  match outcome with
  | .error err => return err
  | .ok done =>
    Script.diagnostic done.messages
    if let some e ← onChanges ctx done then return e
    if let .error err ← RootScripts.run ctx .afterInstall then return err
    report ctx {done with messages := ""}

end Vnpm.Runtime.Reify
