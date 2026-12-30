import Vnpm.Runtime.LinkedScripts
import Vnpm.Runtime.IsolatedKey

namespace Vnpm.Runtime.Linked

open Graph Config CLI Install.Isolated

def filterFor (ctx : Reify.Context) : Filter :=
  {names := ctx.change.workspaces, includeRoot := ctx.change.includeRoot
   enabled := ctx.cfg.get "workspaces" != some (.flag false)}

def finish (s : Reify.Scheduled) (p : Plan) (tree : Tree) : Reify.Outcome := do
  let completed ← Reify.finish {s with plan.visits := []} tree
  -- A linked ADD counts only a new store package. The --long report
  -- still lists every physical diff entry, including the links.
  let summary := p.report.visits.foldl
    (fun out (c : Install.Diff.Change) => Install.Output.count out c.edit false) completed.summary
  return {completed with plan := p.report, summary}

def install (s : Reify.Scheduled) (snap : Reify.Snapshot) (l : Layout) (p : Plan)
    (logical : Tree) : IO Reify.Outcome := do
  let cfg := s.ctx.cfg
  let only := s.ctx.noBuild
  let obs := s.ctx.observer
  if !only then obs.start "reify:retireShallow"
  let todo ← match tasks l p.changes with
    | .error e => return .error (Reify.attach (← Reify.diagnostic s.ctx e) s.messages)
    | .ok tasks => pure tasks
  let retained ← match tasks l p.retainedLinks with
    | .error e => return .error (Reify.attach (← Reify.diagnostic s.ctx e) s.messages)
    | .ok tasks => pure tasks
  let labels ← if only then pure {} else obs.retiring s.actual p.report
  if !only then
    obs.stop "reify:retireShallow"
    obs.start "reify:createSparse"
  Transaction.withSessionObserved snap.root (failed := obs.failed)
      (reject := Reify.rejected) (recovered := obs.recovered) fun tx => do
    let tx := {tx with labels}
    let (s, staged) ← if only then pure (s, ({} : Reify.Staged)) else do
      obs.stop "reify:createSparse"
      match ← (prepare s tx l p).run with
      | .error e => return .error (Reify.attach e s.messages)
      | .ok data =>
        obs.start "reify:unretire"
        pure data
    let s := {s with messages := s.messages ++ staged.notes, plan.ignored := s.plan.ignored.union staged.failed}
    let present := ((← Transaction.kind (snap.root / "node_modules")) == some .dir ||
      todo.any (fun t => t.item.path.startsWith "node_modules/")) &&
      (!only || Reify.canRefreshHidden snap logical)
    snap.check
    Reify.clean tx s.cleanup
    let built ← if only then pure (Built.mk staged.failed l logical) else do
      publish tx l todo staged
      obs.stop "reify:unretire"
      obs.start "reify:build"
      match ← build s tx l p todo retained staged with
      | .error err => return .error (Reify.attach err s.messages)
      | .ok result =>
        obs.stop "reify:build"
        pure result
    if !only then
      obs.start "reify:trash"
      StoreCleanup.run tx (sweep l (filterFor s.ctx))
      obs.stop "reify:trash"
    let s := {s with plan.ignored := s.plan.ignored.union built.failed}
    let job := do
      let cache ← liftExcept (hidden built.cache (cfg.flag "omit-lockfile-registry-resolved"))
      Reify.publication s snap built.logical present (some cache)
    let job ← match ← job.run with
      | .error e => return .error (Reify.attach (← Reify.diagnostic s.ctx e) s.messages)
      | .ok job => pure job
    let report := finish {s with messages := s.messages ++ job.messages} p job.tree
    if Reify.rejected report then return report
    Reify.saveWrites s tx job.writes
    return job.complete report

/-- Keep the existing disk inventory for scoped diffs. During ci the
    workspace directories survive cleanup but their installed links do
    not. Rebuild the same implicit workspace links as loadActual. -/
def filterInventory (p : Reify.Prepared) : IO (Except Graph.Error Tree) := do
  if !p.cleanup.isEmpty then
    let t := p.tree
    let nodes := t.all.filter fun n => n.isRoot || (n.workspace && !n.isLink)
    return Tree.build t.opts (Graph.Actual.workspaces t.opts nodes)
  if let some t := p.ctx.observed then return .ok t
  loadActual p.ctx.config.graph p.ctx.config.lock (forDiff := true)

def execute (p : Reify.Prepared) (snap : Option Reify.Snapshot) : IO Reify.Outcome := do
  let ctx := p.ctx
  let fail := fun e => do return .error (Reify.attach (← Reify.diagnostic ctx e) p.messages)
  try
    let g ← match project p.tree {
        omitted := ctx.settings.omitted,inert := p.solution.result.inert,
        patches := p.solution.patches} with
      | .error e => return ← fail e
      | .ok g => pure g
    let l ← match (← Isolated.keys g).bind (layout g) with
      | .error e => return ← fail e
      | .ok l => pure l
    let only := ctx.cfg.flag "package-lock-only"
    let f := filterFor ctx
    let actual ← if only || !f.active then pure none else
      match ← filterInventory p with
      | .error e => return ← fail e
      | .ok t => pure (some t)
    let obs ← if only || !p.cleanup.isEmpty then pure {} else observe l
    ctx.observer.stop "reify:loadTrees"
    if !only then ctx.observer.start "reify:diffTrees"
    let planned := do
      let changes ← if only then pure ({} : Install.Isolated.Plan) else plan l f {obs with actual}
      let sources ← fetchPlan l changes
      return (changes,sources)
    let (changes,sources) ← match planned with
      | .error e => return ← fail e
      | .ok result => pure result
    if !only then ctx.observer.stop "reify:diffTrees"
    let s : Reify.Scheduled := ⟨p,p.tree,sources⟩
    -- A preview or lock-only pass still inspects the contents of
    -- bundlers. Keep the projection and counts on the physical layout,
    -- but write the expanded logical inventory to the project lock.
    let logical ← if ctx.preview || only then do
        match ← BundlePlan.complete s with
        | .error e => return .error e
        | .ok report => pure report.inventory.tree
      else pure s.tree
    let s ← if ctx.preview || only then do
        let ready ← Reify.quick s logical
        if let some err ← ctx.observer.audit.blocked ready.ctx.checked then return .error err
        pure ready
      else pure s
    match snap with
    | none => pure <| finish s changes logical
    | some snap => install s snap l changes logical
  catch e => return .error (Reify.attach (commandError ctx.cfg "EINSTALL" e.toString) p.messages)

end Vnpm.Runtime.Linked
