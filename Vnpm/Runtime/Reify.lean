import Vnpm.Install.Command
import Vnpm.Runtime.BuildScripts
import Vnpm.Runtime.Builtin
import Vnpm.Lifecycle.Reify
import Vnpm.CLI.InstallScriptsLog
import Vnpm.Install.Output
import Vnpm.Runtime.InstallAudit
import Vnpm.Audit.Repair
import Vnpm.Runtime.Manifests
import Vnpm.Runtime.ExtensionHash
import Vnpm.Install.Diagnostics
import Vnpm.Runtime.PeerFailure
import Vnpm.Graph.Selection

namespace Vnpm.Runtime.Reify

open CLI Config Graph Install Resolver

/-- A caller can consume the same solver events and results as a direct
    ideal-tree invocation. The npm command path has no observer by default. -/
structure Observer where
  notify : Resolver.Progress.Observer IO := Resolver.Progress.ignore
  start : String → IO Unit := fun _ => pure ()
  stop : String → IO Unit := fun _ => pure ()
  retiring : Tree → Diff.Plan → IO (Graph.Map String) := fun _ _ => pure {}
  recovered : Nat → Nat → IO Unit := fun _ _ => pure ()
  running : Node → String → Json → IO Unit := fun _ _ _ => pure ()
  build : BuildScripts.Observer := {}
  audit : InstallAudit.Options := {}
  unpackFailure : HttpClient.PackageError → IO Unit := fun _ => pure ()
  settled : Except Resolve.Failure Resolve.Solution → IO Unit := fun _ => pure ()
  rollbackFailed : Result → String → BaseIO Unit := fun _ _ => pure ()

structure Context where
  loaded : Loaded
  doc : CommandDoc
  change : Requests.Change
  config : IdealInput.Options
  settings : Settings
  session : Manifests.Session
  scripts : Script.Session
  dry : Bool
  start : Nat
  invalidRemoval : Option String := none
  linkRoots : List String := []
  access : Lifecycle.Reify.Access := {}
  userConfig : Option Layers := none
  observed : Option Tree := none
  hasPackage : Bool := false
  checked : InstallAudit.Check := none
  prior : Option Audit.Analysis := none
  audited : Option Tree := none
  observer : Observer := {}
  /-- A direct audit without a lock already built this ideal tree. -/
  ideal : Option Resolve.Solution := none

def Context.cfg (ctx : Context) := ctx.loaded.config
def Context.display (ctx : Context) := ctx.userConfig.getD ctx.cfg
def Context.cmd (ctx : Context) := ctx.doc.path

/-- A ci invocation has two switches. The CLI verifies the lock and uses
    its own dry flag for cleanup. Arborist's cached flag can also suppress
    extraction, builds and every metadata write after that point. -/
def Context.preview (ctx : Context) :=
  ctx.dry || (ctx.cmd == "ci" && ctx.loaded.ciPreview)

def Context.noBuild (ctx : Context) :=
  ctx.cfg.flag "package-lock-only" || (ctx.cmd == "ci" && ctx.loaded.ciPreview)

structure Prepared where
  ctx : Context
  solution : Resolve.Solution
  cleanup : List String
  messages : String

def Prepared.tree (p : Prepared) := p.solution.result.tree

structure Scheduled extends Prepared where
  actual : Tree
  plan : Install.Diff.Plan

def hostLibc (platform : String) : IO String := do
  if platform != "linux" then return ""
  if let .ok res ← (IO.Process.output {
      cmd := "/usr/bin/getconf",
      args := #["GNU_LIBC_VERSION"], inheritEnv := false}).toBaseIO then
    if res.exitCode == 0 && res.stdout.startsWith "glibc " then return "glibc"
  return "musl"

def context (loaded : Loaded) (doc : CommandDoc) (change : Requests.Change)
    (config : IdealInput.Options) (start : Nat) (invalidRemoval : Option String) (save : Bool) :
    IO (Except Result Context) := do
  let cmd := doc.path
  let cfg := loaded.config
  let client ← match ← HttpClient.client loaded cmd with
    | .error e => return .error (commandError cfg e.code e.message)
    | .ok cl => pure cl
  let session ← Manifests.start client
  let s := Install.settings cfg cmd client.platform (← hostLibc client.platform.os)
  let settings := {s with save}
  let hasPackage ← isFile (Path.absolute loaded.paths.localPrefix "package.json")
  return .ok {loaded, doc, change, config, settings, session, scripts := ← Script.session cmd
              dry := Install.Command.dry cfg cmd, start, invalidRemoval, hasPackage}

def prepare (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO (Except Result Context) := do
  let start ← IO.monoMsNow
  let cmd := doc.path
  let cfg := loaded.config
  if let some err := Install.Command.validate cfg doc args then return .error err
  let (args, invalidRemoval) ← if cmd == "uninstall" && args.isEmpty && cfg.isGlobal then do
      let dir := loaded.paths.localPrefix
      let (pkg, err) ← Actual.readManifest dir
      if let some e := err then
        if ["ENOENT","ENOTDIR"].contains e.code then return .error (usageError cfg doc)
        if let .error result ← readDocument cfg dir then return .error result
        return .error (commandError cfg e.code e.message)
      -- Arborist validates the inferred argument after creating the global root.
      match pkg.get? "name" with
      | some (.str name) => pure ([name], none)
      | none => pure ([""], some "Cannot read properties of undefined (reading 'indexOf')")
      | some .null => pure ([""], some "Cannot read properties of null (reading 'name')")
      | _ => pure ([""], some "arg.indexOf is not a function")
    else pure (args, none)
  let members ← match ← targets loaded false true with
    | .error e => return .error e
    | .ok targets => pure (targets.filterMap (·.workspace))
  let config := Install.input loaded cmd
  let c := Install.arguments loaded cmd args members
  let mut observed := none
  let change ← if Install.Command.dedupe cmd then do
      let t ← match ← loadVirtual config.graph config.lock with
        | .ok t => pure t
        | .error _ =>
          match ← loadActual config.graph config.lock (forDiff := true) with
          | .ok t =>
            observed := some t
            pure t
          | .error e => return .error (graphError cfg cmd config.graph.root e)
      pure {c with update := Install.Command.duplicates t}
    else pure c
  let result ← context loaded doc change config start invalidRemoval
    (!Install.Command.dedupe cmd && Install.save cfg cmd)
  return result.map fun ctx => {ctx with observed}

def missingBins (actual ideal : Tree)
    (view : String → String → Option String := fun _ path => some path) : IO Locations := do
  let mut missing : Locations := {}
  for n in ideal.all do
    if !actual.nodes.contains n.location then continue
    for (path, _) in Install.Command.binFiles ideal n do
      let some observed := view n.location path | do
        missing := missing.insert n.location
        break
      if !(← (System.FilePath.mk observed).pathExists) then
        missing := missing.insert n.location
        break
  return missing

def attach (r : Result) (notes : String) : Result := {r with stderr := notes ++ r.stderr}

def diagnostic (ctx : Context) (e : Graph.Error) : IO Result := do
  if let some d ← ctx.session.diagnostic? e then return d.result
  for template in [Patches.missing "", Patches.escapeError ""] do
    if e.code == template.code then
      if let some path := e.message.dropPrefix? template.message then
        let cfg := ctx.cfg
        let stderr := ScriptLog.line cfg "error" "code" e.code ++ ScriptLog.line cfg "error" "path" path.toString ++
          logLines cfg "error" e.message ++ exitLog cfg
        return {commandError cfg e.code e.message with stderr}
  if e.code == "EJSONPARSE" then
    if let .error err ← readDocument ctx.cfg ctx.config.graph.root then return err
  return graphError ctx.cfg ctx.cmd ctx.config.graph.root e

def notes (cfg : Layers) (entries : Resolve.Notes) :=
  String.join (entries.map (fun (key, msg) => Install.Command.warning cfg key msg))

def peerWarnings (cfg : Layers) (warnings : List Place.Conflict) : String :=
  String.join (warnings.map fun w => CLI.PeerReport.warning cfg w.report)

def patchNotices (cfg : Layers) (removed : List Patches.Selector) :=
  String.join (removed.map fun rule => ScriptLog.line cfg "notice" "patch" (Patches.removalNotice rule))

def failed (ctx : Context) (error : Ideal.Error) : IO Result := do
  let cfg := ctx.cfg
  if let .peer c := error then
    return ← PeerFailure.render cfg error.reason.message ctx.settings.placement.strict c.explanation
  if let .placement c := error then
    if let some evidence := c.failure then
      return ← PeerFailure.render cfg error.reason.message c.strict evidence
  if let .package f := error then
    let msg := Install.Diagnostics.engineWarnings cfg ctx.settings f.warnings
    if let some n := f.node then
      if f.error.code == "EBADPLATFORM" then
        return attach (Install.Diagnostics.platformError cfg ctx.settings n) msg
      if f.error.code == "EBADENGINE" then
        return attach (Install.Diagnostics.engineError cfg ctx.settings n) msg
    return attach (← diagnostic ctx f.error) msg
  diagnostic ctx error.reason

def loadCiLock (opts : Graph.Options) (lock : Lockfile.Options) : IO (Except Graph.Error Tree) := do
  match ← loadLock opts.root opts.home lock (install := true) with
  | .error e => return .error e
  | .ok state => virtualFrom opts state

def resolve (ctx : Context) : IO (Except Result Prepared) := do
  let cfg := ctx.cfg
  if let some reason := ctx.invalidRemoval then return .error (commandError cfg "" reason)
  let session := ctx.session
  let graph := ctx.config.graph
  let allow := ctx.cmd != "ci" && cfg.read .cli "allow-unused-patches" == some (.flag true)
  let source := ctx.loaded.ctx
  let locked ← if ctx.cmd == "ci" then do
      match ← loadCiLock graph ctx.config.lock with
      | .error _ => return .error (usageError cfg ctx.doc (reason := Ci.missing))
      | .ok tree => pure (some tree)
    else pure none
  -- Reify starts the physical scan alongside the ideal tree. With an
  -- active extension its side effects must precede candidate callbacks.
  let deferred := ctx.cmd == "prune" || (ctx.access.preflight && cfg.strictScriptReview)
  let active ← if cfg.flag "package-lock-only" || graph.extension.ignore ||
      graph.extensionHost.isNone || ctx.observed.isSome then pure false
    else pure (← Extension.discover graph.root graph.extension.file).toOption.join.isSome
  let mut observed := ctx.observed
  if active && !deferred then
    match ← loadActual graph ctx.config.lock (forDiff := true) with
    | .error e => return .error (attach (← diagnostic ctx e) (Install.Command.initial cfg ctx.cmd))
    | .ok t => observed := some t
  let proposed ← match ctx.ideal with
    | some sol => pure (.ok sol)
    | none => do
      ctx.observer.start "idealTree"
      let result ← Resolve.run ctx.config ctx.settings session.fetch ⟨source.cwd, source.home⟩
        ctx.change {} session.prefetch allow ctx.audited ctx.observer.notify
      ctx.observer.stop "idealTree"
      pure result
  ctx.observer.settled proposed
  let initial := Install.Command.initial cfg ctx.cmd ++ (← session.journal.get).notices
  let sol ← match proposed with
    | .error e =>
      let r ← failed ctx e.rejection.error
      return .error (attach r (initial ++ notes cfg e.notes ++
        peerWarnings cfg e.rejection.warnings ++ patchNotices cfg e.dropped))
    | .ok sol => pure sol
  let messages := initial ++ notes cfg sol.notes ++ peerWarnings cfg sol.result.warnings ++
    Install.Diagnostics.engineWarnings cfg ctx.settings sol.result.engineWarnings ++ notes cfg sol.after ++
    patchNotices cfg sol.patches.dropped
  if ctx.access.preflight then
    let opts := ctx.access.options cfg sol.result.inert
    let oneOff := ctx.access.oneOff
    if let some e ← BuildScripts.preflight ctx.display sol.result.tree opts oneOff then
      return .error (attach e messages)
  let mut roots := []
  if let some t := locked then
    let ideal := sol.result.tree
    let file ← Extension.fingerprint graph.root graph.extension.file
    let errors := Ci.validate sol.state t ideal sol.patches sol.extensionHash file
    match Ci.cleanup errors ctx.dry (ideal.opts.root :: ideal.opts.workspaces.map Prod.snd) with
    | .error msg => return .error (attach (usageError cfg ctx.doc (reason := msg)) messages)
    | .ok paths => roots := paths
  if active && deferred then
    match ← loadActual graph ctx.config.lock (forDiff := true) with
    | .error e => return .error (attach (← diagnostic ctx e) messages)
    | .ok t => observed := some t
  return .ok ⟨{ctx with observed}, sol, roots, messages⟩

def bootstrap (p : Prepared) : Except Graph.Error Tree := do
  let t := p.tree
  -- ci will clear the root's and all members' node_modules. Compute the
  -- post-cleanup diff without touching the working tree first.
  Tree.build t.opts (t.all.filter (fun n => n.isRoot || (n.workspace && !n.isLink)))

def schedule (p : Prepared) : IO (Except Result Scheduled) := do
  let ctx := p.ctx
  let cfg := ctx.cfg
  let ideal := p.tree
  if cfg.flag "package-lock-only" then
    ctx.observer.stop "reify:loadTrees"
    return .ok ⟨p, ideal, {}⟩
  let scanned ← if !p.cleanup.isEmpty then pure (bootstrap p)
    else if let some t := ctx.observed then pure (.ok t)
    else loadActual ctx.config.graph ctx.config.lock (forDiff := true)
  let actual ← match scanned with
    | .error e => return .error (attach (← diagnostic ctx e) p.messages)
    | .ok t => pure t
  ctx.observer.stop "reify:loadTrees"
  ctx.observer.start "reify:diffTrees"
  if cfg.isGlobal && p.solution.prepared.missingName then
    let msg := "Cannot destructure property 'name' of '.for' as it is undefined."
    return .error (attach (commandError cfg "" msg) p.messages)
  let opts : Install.Diff.Options := {
    inert := p.solution.result.inert, omitted := ctx.settings.omitted
    missingBins := ← missingBins actual ideal
    patches := p.solution.patches
    filterNodes := Install.Command.filters cfg actual ideal ctx.change p.solution.prepared.settings }
  match Install.Diff.calculate actual ideal opts with
  | .error e => return .error (attach (← diagnostic ctx e) p.messages)
  | .ok plan =>
    ctx.observer.stop "reify:diffTrees"
    return .ok ⟨p, actual, plan⟩

def quick (s : Scheduled) (tree : Tree) : IO Scheduled := do
  let c := s.ctx
  if c.preview then
    if let some state := c.prior then
      return {s with ctx.checked := some (.ok (Audit.Repair.preview state tree))}
    return s
  if !c.observer.audit.enabled then return s
  if !QuickAudit.enabled c.display c.cmd c.hasPackage c.dry c.access.oneOff then return s
  c.observer.start "reify:audit"
  let priorNames := if Install.Command.dedupe c.cmd then
      s.solution.initial.all.map (·.packageName)
    else []
  let some (answer,notices) ← InstallAudit.run c.loaded.ctx.nodeExe c.session.client tree
    c.change.workspaces (c.cmd == "audit") (← c.session.journal.get).documents c.observer.audit priorNames | return s
  c.observer.stop "reify:audit"
  return {s with ctx.checked := answer,messages := s.messages ++ notices}

def pruneTargets (s : Scheduled) (tree : Tree) : Except Graph.Error (List Node) := do
  if s.ctx.cmd != "prune" || s.ctx.cfg.get "workspaces" != some (.flag false) then return []
  let keep ← Selection.withoutWorkspaces tree
  return tree.all.filter (fun n => n.parent.isSome && !keep.contains n.location)

/-- After merging a filtered install, unlinked filesystem tops no longer
    belong to the returned tree. This is a graph-only operation. -/
def orphanTops (tree : Tree) : List Node :=
  let targets : Locations := .ofList (tree.all.filterMap (·.link))
  tree.all.filter fun n => !n.isRoot && n.parent.isNone && !targets.contains n.location

def projected (s : Scheduled) (tree : Tree) : Except Graph.Error Tree := do
  let inactive := s.solution.result.inert.union s.plan.ignored
  let retainedFlags := tree.flags
  let mut tree ← Mutation.remove tree inactive
  tree := {tree with flags := retainedFlags}
  let drop ← pruneTargets s tree
  if !drop.isEmpty then
    let next ← Mutation.remove tree (.ofList (drop.map (·.location)))
    tree := {next with flags := retainedFlags}
  if let some included := s.plan.selected then
    let retained := s.actual.all.filter (fun n => !included.contains n.location)
    let work := tree.all.filter (fun n => included.contains n.location)
    tree ← Mutation.reconnect tree (work ++ retained)
    tree ← Mutation.remove tree (.ofList ((orphanTops tree).map (·.location)))
    tree ← Flags.calculate tree
  return tree

/-- A repair of a previously loaded virtual tree keeps its dependency
    labels if no package was placed. Never import reachability from the
    lock into the verified install plan, even if the lock was inconsistent. -/
def priorLabel (virtualTree : Tree) (n : Node) (computed : Flags) : Flags :=
  match virtualTree.node? n.location with
  | none => computed
  | some old =>
    if old.packageName == n.packageName && old.version == n.version &&
        old.link == n.link && old.integrity == n.integrity then
      {virtualTree.flagsAt n.location with extraneous := computed.extraneous}
    else computed

def auditLabels (prior : Option Tree) (source : IdealInput.Source) (changed : Bool)
    (t : Tree) : Tree :=
  match prior with
  | some v =>
    if source == .virtual && !changed && v.opts.root == t.opts.root then
      {t with flags := t.nodes.map fun k n => priorLabel v n (t.flagsAt k)}
    else t
  | none => t

/-- Only used to serialize a lockfile or print the final diagnostic.
    Filtering, verification, permissions and script errors use the
    recomputed graph, even when the lock marked a required node optional. -/
def metadataTree (ctx : Context) (sol : Resolve.Solution) :=
  auditLabels ctx.audited sol.source sol.result.changed

/-- Manifest validation occurs after the package transaction, before
    publishing any metadata or running root post-install hooks. -/
inductive SaveError where
  | missingEdge
  | invalidComparator (token : String)
  deriving Repr, DecidableEq, BEq

def SaveError.message : SaveError → String
  | .missingEdge => "Cannot read properties of undefined (reading 'spec')"
  | .invalidComparator token => "Invalid comparator: " ++ token

/-- Delay observable output until after metadata publication, dependency
    events and project hooks. Keep the exact tree that was committed. -/
structure Completed where
  tree : Tree
  plan : Install.Diff.Plan
  summary : Install.Output.Summary
  messages : String
  checked : InstallAudit.Check
  saveError : Option SaveError := none

abbrev Outcome := Except Result Completed

def Observer.failed (obs : Observer) (outcome : Outcome) (report : String) : BaseIO Unit :=
  match outcome with
  | .error result => obs.rollbackFailed result report
  | .ok _ => pure ()

def finish (s : Scheduled) (tree : Tree) : Outcome := do
  let cfg := s.ctx.cfg
  let fail := fun (e : Graph.Error) => attach (commandError cfg e.code e.message) s.messages
  let tree ← (projected s tree).mapError fail
  let summary ← (Install.Output.summarize s.plan tree (cfg.flag "fund")).mapError fail
  return ⟨tree,s.plan,summary,s.messages,s.ctx.checked,none⟩

def report (ctx : Context) (completed : Completed) : IO Result := do
  if !ctx.access.report then return {stderr := completed.messages}
  let cfg := ctx.display
  let t := completed.tree
  if t.opts.global then
    let env := ctx.loaded.ctx
    let allowed := Install.GlobalLayout.directories ⟨env.cwd, env.home⟩ ctx.change.add
    if let some err ← Runtime.Builtin.preserve cfg t completed.plan allowed then
      return attach err completed.messages
  let members := String.join (t.all.map (InstallScriptsLog.workspace cfg))
  let pending ← Review.collect t (ctx.access.options cfg)
  let elapsed := (← IO.monoMsNow) - ctx.start
  if let some (.error r) := completed.checked then return attach r completed.messages
  let audit := (completed.checked.bind Except.toOption).map (QuickAudit.inventory t)
  let summary := QuickAudit.count completed.summary t audit
  let output := QuickAudit.output cfg (ctx.cmd == "audit") audit (pending.map InstallScriptsLog.entry)
    completed.plan summary elapsed ctx.dry
  match output with
  | .error err => return attach err (completed.messages ++ members)
  | .ok r =>
    let r := {r with stderr := completed.messages ++ members ++ InstallScriptsLog.message cfg pending}
    if ctx.cmd == "audit" then
      if let some audit := audit then return Audit.Repair.conclude cfg audit r
    return r

end Vnpm.Runtime.Reify
