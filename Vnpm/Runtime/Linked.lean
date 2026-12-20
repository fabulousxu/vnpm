import Vnpm.Runtime.LinkedFiles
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

def preflight (s : Reify.Scheduled) (l : Layout) (todo : List (Task l)) : Except Graph.Error Unit := do
  if s.ctx.cfg.flag "ignore-scripts" then return
  for task in todo do
    let n ← l.node task.item
    if Install.Materialize.hasHooks n.pkg ["preinstall","prepare","install","postinstall"] then
      throw ⟨"ENOTSUP","vnpm does not yet execute dependency install hooks"⟩

def install (s : Reify.Scheduled) (snap : Reify.Snapshot) (l : Layout) (p : Plan) : IO Reify.Outcome := do
  let cfg := s.ctx.cfg
  let only := cfg.flag "package-lock-only"
  let todo ← match tasks l p.changes with
    | .error e => return .error (Reify.attach (← Reify.diagnostic s.ctx e) s.messages)
    | .ok tasks => pure tasks
  let retained ← match tasks l p.retainedLinks with
    | .error e => return .error (Reify.attach (← Reify.diagnostic s.ctx e) s.messages)
    | .ok tasks => pure tasks
  if !only then
    if let .error e := preflight s l (todo ++ retained) then return .error (Reify.attach (← Reify.diagnostic s.ctx e) s.messages)
  Transaction.withSession snap.root fun tx => do
    let staged ← match ← (Reify.prepareFiles s tx).run with
      | .error e => return .error (Reify.attach e s.messages)
      | .ok data => pure data
    let s := {s with messages := s.messages ++ staged.notes, plan.ignored := s.plan.ignored.union staged.failed}
    let present := (← Transaction.kind (snap.root / "node_modules")) == some .dir ||
      todo.any (fun t => t.item.path.startsWith "node_modules/")
    let job := do
      let cache ← hidden l (cfg.flag "omit-lockfile-registry-resolved")
      Reify.publication s snap s.tree present (some cache)
    let job ← match job with
      | .error e => return .error (Reify.attach (← Reify.diagnostic s.ctx e) s.messages)
      | .ok job => pure job
    let report := finish {s with messages := s.messages ++ job.messages} p job.tree
    if Reify.rejected report then return report
    snap.check
    Reify.clean tx s.cleanup
    if !only then publish tx l todo retained staged (filterFor s.ctx) (cfg.flag "bin-links")
    tx.write job.writes
    return report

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
    let obs ← if only || !p.cleanup.isEmpty then pure {} else observe l
    let planned := do
      let changes ← if only then pure ({} : Install.Isolated.Plan) else plan l (filterFor ctx) obs
      let sources ← fetchPlan l changes
      return (changes,sources)
    let (changes,sources) ← match planned with
      | .error e => return ← fail e
      | .ok result => pure result
    let s : Reify.Scheduled := ⟨p,p.tree,sources⟩
    match snap with
    | none => pure <| finish s changes s.tree
    | some snap => install s snap l changes
  catch e => return .error (Reify.attach (commandError ctx.cfg "EINSTALL" e.toString) p.messages)

end Vnpm.Runtime.Linked
