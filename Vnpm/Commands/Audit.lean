import Vnpm.CLI.AuditReport
import Vnpm.Runtime.AuditGraph
import Vnpm.Runtime.AuditSignatures
import Vnpm.Runtime.ExecuteInstall
import Vnpm.Runtime.Review

namespace Vnpm.AuditCommand

open Vnpm.Runtime Vnpm.Audit CLI Config RegistryAPI

def tree (loaded : Loaded) (doc : CommandDoc) : Run Graph.Tree := do
  let cfg := loaded.config
  if cfg.flag "package-lock" || cfg.flag "package-lock-only" then
    let opts := graphOptions loaded
    let state ← loadVirtual opts {requested := (cfg.string "lockfile-version").toNat?}
    return ← take (state.mapError (graphError cfg "audit" opts.root))
  let ctx ← take (← Reify.prepare loaded doc [])
  let prepared ← take (← Reify.resolve ctx)
  log prepared.messages
  return prepared.tree

def inventory (loaded : Loaded) (doc : CommandDoc) : Run Bulk.Scope := do
  let cfg := loaded.config
  let targets ← take (← Vnpm.Runtime.targets loaded false true)
  let t ← tree loaded doc
  let locations := targets.filterMap fun m => do
    guard m.workspace.isSome
    let loc := Path.relative t.opts.root m.path
    guard (t.nodes.contains loc)
    return loc
  take ((Bulk.scope t locations cfg).mapError (graphError cfg "audit" t.opts.root))

def showReport (cfg : Layers) (report : Report) : Run Result := do
  let mode := if cfg.flag "json" then "json" else "detail"
  let output ← value cfg (AuditReport.render (cfg.string "color" == "always") report mode)
  return {Result.output output with exitCode := report.exitCode (cfg.string "audit-level")}

def repair (loaded : Loaded) (doc : CommandDoc) (policy : Lifecycle.AllowScripts.Resolution)
    (scope : Bulk.Scope) (ctx : Reify.Context) (prior : Option Reify.Snapshot)
    (answer : AuditClient.Answer) : Run Result := do
  let cfg := loaded.config
  let job ← match answer with
    | .error e => pure {ctx with checked := some (.error (AuditClient.error cfg e))}
    | .ok body => do
      let entries ← value cfg (Bulk.advisories body)
      let (state,docs) ← AuditGraph.evaluate ctx.session.client scope entries
      let plan ← take ((Repair.plan cfg scope.tree state).mapError (commandError cfg "EAUDIT"))
      log plan.messages
      ctx.session.journal.modify (fun j => {j with documents := docs})
      pure {ctx with prior := some state,session.avoid := plan.avoid
                     settings.vulnerable := state.vulnerable,settings.replacements := plan.edits}
  let messages := (← get).errors
  modify fun o => {o with errors := ""}
  Script.diagnostic messages
  Reify.execute {job with access := Lifecycle.Reify.explicit doc.path policy,audited := some scope.tree} prior

def execute (loaded : Loaded) (doc : CommandDoc) (args : List String) : Run Result := do
  let cfg := loaded.config
  let fix := args.head? == some "fix"
  let signatures := args.head? == some "signatures"
  log (Install.QuickAudit.warning cfg)
  if fix && !cfg.flag "package-lock" then
    throw (usageError cfg doc "" "fix cannot be used without a package-lock")
  if cfg.isGlobal then
    throw (commandError cfg "EAUDITGLOBAL" (if signatures then
      "`npm audit signatures` does not support global packages" else "`npm audit` does not support testing globals"))
  if signatures then return ← AuditSignatures.run loaded
  let policy ← take (← Review.configure loaded)
  log (Review.warnings cfg policy)
  let job ← if fix then do
      let ctx ← take (← Reify.prepare loaded doc [])
      let prior ← if ctx.dry then pure none else do
        let .ok snap ← (Reify.capture ctx).toBaseIO |
          throw (commandError cfg "EINSTALL" "Could not snapshot the project before audit")
        pure (some snap)
      pure (some (ctx,prior))
    else pure none
  let s ← inventory loaded doc
  let cl ← if let some (ctx,_) := job then pure ctx.session.client else start loaded "audit"
  let (answer,notice) ← AuditClient.query loaded.ctx.nodeExe cl s
  log notice
  if let some (ctx,prior) := job then return ← repair loaded doc policy s ctx prior answer
  let body ← take (answer.mapError (AuditClient.error cfg))
  let entries ← value cfg (Bulk.advisories body)
  let analysis ← AuditGraph.analyze cl s entries
  showReport cfg (analysis.report s.tree)

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result :=
  RegistryAPI.run (execute loaded doc args)

end Vnpm.AuditCommand
