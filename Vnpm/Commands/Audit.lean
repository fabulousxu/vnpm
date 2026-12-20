import Vnpm.CLI.AuditReport
import Vnpm.Runtime.AuditClient
import Vnpm.Runtime.Reify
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
  let policy ← take (← Review.configure loaded)
  log (Review.warnings cfg policy)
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

def execute (loaded : Loaded) (doc : CommandDoc) (args : List String) : Run Result := do
  let cfg := loaded.config
  let fix := args.head? == some "fix"
  let signatures := args.head? == some "signatures"
  if cfg.isGlobal && cfg.flag "audit" && (cfg.find "audit").any (·.1 != .defaults) then
    log (Install.Command.warning cfg "config" "includes both --global and --audit, which is currently unsupported.")
  if fix && !cfg.flag "package-lock" then
    throw (usageError cfg doc "" "fix cannot be used without a package-lock")
  if cfg.isGlobal then
    throw (commandError cfg "EAUDITGLOBAL" (if signatures then
      "`npm audit signatures` does not support global packages" else "`npm audit` does not support testing globals"))
  if signatures then throw (.failure "vnpm: command 'audit signatures' is not implemented")
  let s ← inventory loaded doc
  let cl ← start loaded "audit"
  let (answer,notice) ← AuditClient.query loaded.ctx.nodeExe cl s
  log notice
  let body ← take (answer.mapError (AuditClient.error cfg))
  let entries ← value cfg (Bulk.advisories body)
  if !entries.isEmpty then throw (commandError cfg "EAUDIT" "Advisories received but not yet evaluated")
  if fix then throw (.failure "vnpm: command 'audit fix' is not implemented")
  showReport cfg (Report.fromTree s.tree [])

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result :=
  RegistryAPI.run (execute loaded doc args)

end Vnpm.AuditCommand
