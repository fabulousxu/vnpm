import Vnpm.Install.Assign
import Vnpm.Runtime.Unpack
import Vnpm.Runtime.BundlePlan
import Vnpm.Runtime.LinkBins
import Vnpm.Runtime.Retention
import Vnpm.Runtime.PatchApply

namespace Vnpm.Runtime.Reify

open Graph Config CLI Install

def prepareLink (tx : Transaction.Session) (tree : Tree) (node : Node) : IO String := do
  let path ← tx.fresh
  symlink (Materialize.linkTarget tree node) (tx.root / path)
  return path

structure Staged where
  links : Graph.Map String := {}
  packages : Graph.Map Unpack.Unpacked := {}
  notes : String := ""
  failed : Locations := {}
  unpatched : Locations := {}

def deprecation (n : Node) : Option String :=
  let message := n.pkg.get "deprecated"
  let name := if n.packageName.isEmpty then n.name else n.packageName
  if Package.Update.truthy message then
    some (name ++ "@" ++ n.version ++ ": " ++ Inspect.asString message)
  else none

def deprecated (cfg : Layers) (n : Node) : String :=
  ((deprecation n).map (Install.Command.warning cfg "deprecated")).getD ""

def reportDeprecated (s : Scheduled) (n : Node) : IO Unit := do
  if let some msg := deprecation n then
    s.ctx.observer.notify (.warning "deprecated" (Config.redact msg))

private def checkInterrupted (s : Scheduled) (notes : String) : ExceptT Result IO Unit := do
  if let some err ← BuildScripts.terminated s.ctx.cfg s.ctx.scripts then
    throw (attach err notes)
  if ← IO.checkCanceled then
    throw (attach {commandError s.ctx.cfg "" "canceled" with errorCode := "ECANCELED"} notes)

def prepareNodes (s : Scheduled) (tx : Transaction.Session) (nodes : List Node)
    (initial : Staged := {}) (physical : Graph.Map String := {}) : ExceptT Result IO Staged := do
  let cfg := s.ctx.cfg
  let mask ← Extract.processMask
  let mut state := initial
  -- Arborist starts fetches during depth-first descent. Publication uses
  -- the separately validated task list in parent-before-child order.
  let batch ← Unpack.batch s nodes
  let mut failures : Graph.Map HttpClient.PackageError := {}
  if let some err ← s.ctx.observer.audit.blocked s.ctx.checked then throw err
  let missing ← Unpack.initialMisses s.ctx.session.client batch.jobs
  -- Each selected job has at most three stages: compact metadata,
  -- full metadata on 404, then materialization. Preserve input order
  -- within each round, even when a sibling has failed.
  let mut work := batch.jobs.map (Unpack.Transfer.begin batch.settle)
  for _ in [:Unpack.Transfer.rounds] do
    if work.isEmpty then break
    let mut later := []
    for task in work do
      if batch.settle then checkInterrupted s state.notes
      let .ready job selected := task | do
        later := (← task.fetch s.ctx.session) :: later
        continue
      let node := job.node
      let warning := deprecated s.ctx.cfg node
      let timer := "reifyNode:" ++ physical[node.location]?.getD node.location
      s.ctx.observer.start timer
      if node.isLink then
        let path ← prepareLink tx s.tree node
        reportDeprecated s node
        state := {state with links := state.links.insert node.location path, notes := state.notes ++ warning}
        s.ctx.observer.stop timer
        continue
      match ← (Unpack.stageJob s tx job mask missing selected).run with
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
              let error := PatchApply.linked node.name
              let msg := error.message
              let result := commandError cfg error.code msg
              let stderr := ScriptLog.line cfg "error" "code" error.code ++
                ScriptLog.line cfg "error" "path" patch.path ++ logLines cfg "error" msg ++ exitLog cfg
              throw (attach {result with stderr} state.notes)
            state := {state with unpatched := state.unpatched.insert node.location
                                 notes := state.notes ++ PatchApply.ignored cfg node.name patch.path e.message}
        reportDeprecated s node
        state := {state with notes := state.notes ++ warning}
      | .error e =>
        if batch.deferFailure (s.tree.flagsAt node.location).optional e selected then
          -- Remote requests are already in flight in Arborist. Finish the
          -- batch before surfacing its first failure in the input order.
          failures := failures.insert node.location e
          s.ctx.observer.stop timer
          continue
        let failed := if e.code.isEmpty || e.code.startsWith Install.Retention.patchPrefix then none
          else Install.Retention.dropOnError s.tree state.failed node.location
        let some failed := failed | do
          s.ctx.observer.unpackFailure e
          throw (attach e.result state.notes)
        if let some failure ← BuildScripts.terminated cfg s.ctx.scripts then
          throw (attach failure state.notes)
        s.ctx.observer.build.dropped s.tree node node.location state.failed failed
        state := {state with failed, notes := state.notes ++ e.notice}
      s.ctx.observer.stop timer
    work := later.reverse
  if !work.isEmpty then
    throw (commandError cfg "EINVALIDTREE" "Incomplete registry transfer")
  if batch.settle then checkInterrupted s state.notes
  if !failures.isEmpty then
    let some e := Unpack.firstFailure nodes failures |
      throw (commandError cfg "EINVALIDTREE" "Failed download missing from the installation plan")
    s.ctx.observer.unpackFailure e
    throw (attach e.result state.notes)
  return state

def unpack (s : Scheduled) (tx : Transaction.Session) (nodes : List Node)
    (initial : Staged := {}) : ExceptT Result IO Staged := do
  s.ctx.observer.start "reify:unpack"
  let staged ← prepareNodes s tx nodes initial
  s.ctx.observer.stop "reify:unpack"
  return staged

def prepareFiles (s : Scheduled) (tx : Transaction.Session) : ExceptT Result IO Staged :=
  unpack s tx (RegistrySource.queue s.tree s.plan (s.ctx.cfg.flag "force"))

/-- Unpack bundlers before fetching other nodes. The new inventory may
    shadow one of the previously hoisted packages. -/
def prepareTree (s : Scheduled) (tx : Transaction.Session) :
    ExceptT Result IO (Scheduled × Staged × BundlePlan.Report) := do
  s.ctx.observer.start "reify:loadBundles"
  let sources := (RegistrySource.queue s.tree s.plan (s.ctx.cfg.flag "force")).filter BundlePayload.declared
  if sources.isEmpty then
    s.ctx.observer.stop "reify:loadBundles"
    let s ← quick s s.tree
    return (s,← prepareFiles s tx,⟨{tree := s.tree},s.plan⟩)
  let staged ← prepareNodes s tx sources
  let report ← match ← BundlePlan.expanded s tx sources staged.packages with
    | .error e => throw (attach (← diagnostic s.ctx e) staged.notes)
    | .ok result => pure result
  let plan := BundlePayload.actions report.inventory report.plan
  let rest := (RegistrySource.queue report.inventory.tree plan (s.ctx.cfg.flag "force")).filter fun n =>
    !staged.packages.contains n.location && !staged.failed.contains n.location
  s.ctx.observer.stop "reify:loadBundles"
  let s ← quick s report.inventory.tree
  return (s,← unpack s tx rest staged,report)

def applyTasks (s : Scheduled) (scope : Runtime.GlobalLayout.Scope) (todo : List Materialize.Task)
    (staged : Staged) : IO Unit := do
  let tx := scope.packages
  let retained := Install.Retention.children s.tree s.plan staged.failed
  -- A changed parent can contain another changed dependency. Secure all
  -- unchanged islands before replacing even the outermost package.
  let mut saved : Graph.Map Runtime.Retention.Saved := {}
  for task in todo.reverse do
    if staged.failed.contains task.location then continue
    let some children := retained[task.location]? | continue
    saved := saved.insert task.location (← Runtime.Retention.hold tx s.tree children)
  let shallow : Locations := .ofList (s.plan.changes.toList.filterMap fun c =>
    if c.parent.isEmpty then some c.edit.node.location else none)
  for task in todo do
    if staged.failed.contains task.location then continue
    match task.edit with
    | .change old _ | .remove old =>
      Runtime.GlobalLayout.retire scope s.actual old (shallow.contains old.location)
    | .add _ => pure ()
    let path ← match task.edit.desired? with
      | none => pure none
      | some node =>
        if node.isLink then
          match staged.links[node.location]? with
          | some link => pure (some link)
          | none => some <$> prepareLink tx s.tree node
        else pure (staged.packages[task.location]?.map (·.staged))
    let job ← match task.assign path with
      | .error e => throw (IO.userError e.message)
      | .ok job => pure job
    let _ ← tx.replace job
    if path.isSome then Runtime.Retention.restore tx (saved[task.location]?.getD #[])
  for n in Install.Retention.roots s.tree staged.failed do
    if let some prior := s.actual.node? n.location then Runtime.GlobalLayout.retire scope s.actual prior
    tx.retire n.location
  if Materialize.cleanStore s.ctx.cfg s.ctx.change then tx.retire "node_modules/.store"

def writeTasks (s : Scheduled) (plan : Install.Diff.Plan) : Except Graph.Error (List Materialize.Task) := do
  let prune ← pruneTargets s s.tree
  let trash := prune.toArray.map (fun n => Install.Diff.Change.mk (.remove n) "")
  Materialize.tasks {plan with changes := plan.changes ++ trash}

def rejected : Outcome → Bool
  | .error _ => true
  | .ok _ => false

/-- Build changed packages and directly managed links. Bin creation
    is the barrier between prepare and install. A required failure rejects
    every open session, including global bins and linked script edits. -/
def buildTree (s : Scheduled) (scope : Runtime.GlobalLayout.Scope)
    (inventory : BundlePayload.Inventory) (queue : List Node) (staged : Staged)
    (linkBins : List Node → IO Unit) : IO (Except Result (Locations × Option Tree)) := do
  let cfg := s.ctx.cfg
  let tree := inventory.tree
  let active := queue.filter (!staged.failed.contains ·.location)
  if cfg.ignorePackageScripts && !cfg.flag "bin-links" then return .ok (staged.failed,none)
  let failed ← IO.mkRef staged.failed
  let builder : BuildScripts.Builder := {
    loaded := s.ctx.loaded, session := s.ctx.scripts, tree, failed, optional := true, linkBins
    observer := s.ctx.observer.build }
  let supplied := inventory.supplied.toList.filterMap (fun loc => (tree.node? loc).map (·.path))
  let opts := s.ctx.access.build cfg supplied
  let state := s.solution.state
  let ancient := state.loaded && decide (Lockfile.numericVersion (state.originalVersion.getD .null) < 2)
  let items ← BuildScripts.items tree active opts ancient
  let refreshed := Lifecycle.Build.refresh tree items
  if opts.ignore && !(s.ctx.session.client.profile matches .arborist _) then
    linkBins active
    return .ok (staged.failed,refreshed)
  let evidence := items.filterMap (s.ctx.access.evidence opts fun loc =>
    staged.packages[loc]?.map fun data => Package.Normalize.common data.pkg)
  unless evidence.isEmpty do
    if let some e ← BuildScripts.review builder opts evidence false then return .error e
  if let some e ← BuildScripts.executeItems builder opts items then return .error e
  let dropped ← failed.get
  for n in Install.Retention.roots tree dropped do
    if staged.failed.contains n.location then continue
    Runtime.GlobalLayout.retire scope tree n
    scope.packages.retire n.location
  return .ok (dropped,refreshed)

def installTree (s : Scheduled) (snap : Snapshot) : IO Outcome := do
  let cfg := s.ctx.cfg
  let obs := s.ctx.observer
  obs.start "reify:retireShallow"
  let todo ← match writeTasks s s.plan with
    | .error e => return .error (attach (← diagnostic s.ctx e) s.messages)
    | .ok todo => pure todo
  let modules := (← Transaction.kind (snap.root / "node_modules")) == some .dir ||
    Materialize.createsModules todo
  let pending ← IO.mkRef s.messages
  try
    let build := todo.filterMap (·.edit.desired?) ++ Install.Rebuild.retained s.tree s.solution.result.inert s.plan
    if let some conflict ← Runtime.GlobalLayout.conflicts cfg s.tree build then
      return .error (attach conflict s.messages)
    let labels ← obs.retiring s.actual s.plan
    obs.stop "reify:retireShallow"
    obs.start "reify:createSparse"
    return ← Transaction.withSessionObserved snap.root (failed := obs.failed)
        (reject := rejected) (recovered := obs.recovered) fun tx => do
      let tx := {tx with labels}
      obs.stop "reify:createSparse"
      let (s,staged,expanded) ← match ← (prepareTree s tx).run with
        | .error e => return .error (attach e s.messages)
        | .ok data => pure data
      obs.start "reify:unretire"
      let inventory := expanded.inventory
      let tree := inventory.tree
      let s := {s with plan := expanded.plan}
      let physical := BundlePayload.actions inventory s.plan
      let todo ← match writeTasks s physical with
        | .error e => return .error (attach (← diagnostic s.ctx e) s.messages)
        | .ok todo => pure todo
      let build := todo.filterMap (·.edit.desired?) ++ BundlePayload.buildOnly inventory s.plan ++
        Install.Rebuild.retained tree s.solution.result.inert physical
      let queue := Install.Rebuild.expand tree build (cfg.flag "rebuild-bundle")
      let bins := if cfg.flag "bin-links" then queue.filter (!staged.failed.contains ·.location) else []
      let patches := Resolver.Patches.dropRecords s.solution.patches.byLocation staged.unpatched.toList
      let s := {s with plan.ignored := s.plan.ignored.union staged.failed, messages := s.messages ++ staged.notes
                       solution.patches.byLocation := patches}
      let origin := fun (n : Node) =>
        (staged.packages[n.location]?.map (tx.root / ·.staged)).getD (System.FilePath.mk n.path)
      if let some r ← Runtime.GlobalLayout.overlap cfg tree bins origin then return .error (attach r s.messages)
      let normalized := BinLinks.normalize tree bins
      let job ← match ← (publication s snap normalized modules).run with
        | .error e => return .error (attach (← diagnostic s.ctx e) s.messages)
        | .ok job => pure job
      let env := s.ctx.loaded.ctx
      let roots := Install.GlobalLayout.directories ⟨env.cwd,env.home⟩ s.ctx.change.add
      let linking := (s.ctx.cmd == "link" || s.ctx.access.oneOff) && !s.tree.opts.global
      let publish := fun (scope : Runtime.GlobalLayout.Scope) => do
        snap.check
        clean tx s.cleanup
        applyTasks {s with plan := physical} scope todo staged
        let linkBins := fun nodes =>
          if linking then LinkBins.build scope tree nodes s.ctx.linkRoots
          else Runtime.GlobalLayout.build scope tree nodes
        Script.diagnostic s.messages
        pending.set ""
        obs.stop "reify:unretire"
        obs.start "reify:build"
        let (failed,updated) ← match ← buildTree s scope inventory queue staged linkBins with
          | .error err => return .error err
          | .ok failed => pure failed
        obs.stop "reify:build"
        -- Optional failures shrink the visible tree and its hidden lock.
        -- The project lock keeps the complete platform-independent graph.
        let final := {s with plan.ignored := s.plan.ignored.union failed}
        let job ← if failed.size == staged.failed.size && updated.isNone then pure job else do
          let normalized := (updated.map (BinLinks.normalize · bins)).getD normalized
          match ← (publication final snap normalized modules).run with
          | .error e => return .error (← diagnostic s.ctx e)
          | .ok job => pure job
        let outcome := finish {final with messages := job.messages} job.tree
        if rejected outcome then return outcome
        obs.start "reify:trash"
        BundlePlan.clean tx inventory
        obs.stop "reify:trash"
        saveWrites s tx job.writes
        return job.complete outcome
      if linking then
        return ← LinkBins.withScope tx tree bins s.ctx.linkRoots publish rejected
      Runtime.GlobalLayout.withScope tx tree bins roots publish rejected
  catch error => return .error (attach (commandError cfg "EINSTALL" error.toString) (← pending.get))

end Vnpm.Runtime.Reify
