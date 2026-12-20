import Vnpm.Runtime.ExecuteInstall

namespace Vnpm.InstallCommand

open CLI Vnpm.Runtime

def checkSelf (ctx : Reify.Context) (args : List String) : IO (Except Result Unit) := do
  let cfg := ctx.cfg
  if ctx.cmd != "install" || !cfg.isGlobal then return .ok ()
  let some raw := Install.GlobalLayout.selfRequest args | return .ok ()
  let env := ctx.loaded.ctx
  let spec ← match Package.Spec.parse ⟨env.cwd,env.home⟩ raw with
    | .ok value => pure value
    | .error e => return .error (commandError cfg e.code e.message)
  -- The CLI performs a separate pacote lookup before starting Arborist.
  let session ← Manifests.start ctx.session.client
  let fetched ← session.fetch {spec,root := false,link := false,owner := "",full := false}
  let notices := (← session.journal.get).notices
  let pkg ← match fetched with
    | .ok pkg => pure pkg
    | .error e => return .error (Reify.attach (← Reify.diagnostic {ctx with session} e) notices)
  let node := ctx.settings.node
  if !Install.GlobalLayout.selfAllowed pkg node (cfg.flag "force") then
    let n := Graph.Node.create ctx.config.graph.root "node_modules/npm" pkg
    return .error (Reify.attach (Install.Diagnostics.engineError cfg ctx.settings n) notices)
  let warning := if !Install.GlobalLayout.selfAllowed pkg node false then
      Install.Command.warning cfg "install" ("Forcing global npm install with incompatible version " ++
        pkg.text "version" ++ " into node " ++ node)
    else ""
  ctx.session.journal.modify fun j => {j with notices := j.notices ++ notices ++ warning}
  return .ok ()

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  if let some err := Install.Command.validate cfg doc args then return err
  if !cfg.isGlobal && cfg.string "install-strategy" == "linked" then
    return commandError cfg "ENOTSUP" "vnpm does not yet support the linked install strategy"
  match ← Reify.prepare loaded doc args with
  | .error err => return err
  | .ok ctx =>
    if let .error err ← checkSelf ctx args then return err
    Reify.execute ctx

end Vnpm.InstallCommand
