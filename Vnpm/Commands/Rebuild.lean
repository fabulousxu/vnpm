import Vnpm.Install.Rebuild
import Vnpm.Runtime.GlobalLayout
import Vnpm.Runtime.Trees
import Vnpm.Runtime.BuildScripts

namespace Vnpm.RebuildCommand

open CLI Config Vnpm.Runtime Install

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  let policy ← match ← Review.configure loaded with
    | .error e => return e
    | .ok p => pure p
  Script.diagnostic (Review.warnings cfg policy)
  -- edit invokes a nested rebuild. Keep edit as the public command in
  -- child environments and use the same installed inventory as rebuild.
  let project ← match ← projectTree loaded "rebuild" (allowVirtual := false) with
    | .error e => return e
    | .ok p => pure p
  let tree := project.tree
  let ctx := Package.Spec.Context.mk loaded.ctx.cwd loaded.ctx.home
  let nodes ← match Rebuild.select tree ctx args (cfg.get "workspaces" != some (.flag false)) with
    | .error e => return graphError cfg doc.path tree.opts.root e
    | .ok nodes => pure nodes
  let nodes := Rebuild.expand tree nodes (cfg.flag "rebuild-bundle")
  let opts := Review.options cfg policy
  if let some e ← BuildScripts.preflight cfg tree opts then return e
  let session ← Script.session doc.path
  let execute := fun session linkBins => do
    let builder : BuildScripts.Builder := {loaded,session,tree,failed := ← IO.mkRef {},linkBins}
    BuildScripts.execute builder (Lifecycle.Build.settings cfg policy.entries) nodes
  try
    let err ← if cfg.flag "bin-links" && nodes.any (fun n => !(Command.binFiles tree n).isEmpty) then do
      if let some r ← Runtime.GlobalLayout.conflicts cfg tree nodes then return r
      if let some r ← Runtime.GlobalLayout.overlap cfg tree nodes (fun n => n.path) then return r
      let allowed := [loaded.ctx.cwd,loaded.paths.localPrefix] ++ Install.GlobalLayout.directories ctx args
      let root ← IO.FS.realPath tree.opts.root
      Script.withCleanup session fun current =>
        Transaction.withSession root fun tx =>
          Runtime.GlobalLayout.withScope tx tree nodes allowed fun scope =>
            execute current (Runtime.GlobalLayout.build scope tree)
    else execute session (fun _ => pure ())
    if let some e := err then return e
  catch error => return commandError cfg "EINSTALL" error.toString
  return BuildLog.rebuilt cfg (← Review.collect tree opts)

end Vnpm.RebuildCommand
