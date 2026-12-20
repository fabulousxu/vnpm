import Vnpm.Install.Rebuild
import Vnpm.Runtime.BinLinks
import Vnpm.Runtime.Trees

namespace Vnpm.RebuildCommand

open CLI Config Vnpm.Runtime Install

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  if Lifecycle.Policy.projectConflict cfg then return commandError cfg "EALLOWSCRIPTS" Lifecycle.Policy.projectMessage
  let project ← match ← projectTree loaded doc.path (allowVirtual := false) with
    | .error e => return e
    | .ok p => pure p
  let tree := project.tree
  let ctx := Package.Spec.Context.mk loaded.ctx.cwd loaded.ctx.home
  let nodes ← match Rebuild.select tree ctx args (cfg.get "workspaces" != some (.flag false)) with
    | .error e => return graphError cfg doc.path tree.opts.root e
    | .ok nodes => pure nodes
  let nodes := Rebuild.expand tree nodes (cfg.flag "rebuild-bundle")
  if !cfg.flag "ignore-scripts" && nodes.any (fun n =>
      Materialize.hasHooks n.pkg ["preinstall","install","postinstall","prepare"]) then
    return commandError cfg "ENOTSUP" "vnpm does not yet run rebuild hooks"
  if cfg.flag "bin-links" && nodes.any (fun n => !(Command.binFiles tree n).isEmpty) then
    if cfg.isGlobal then return commandError cfg "ENOTSUP" "vnpm does not yet link global executables"
    try
      let root ← IO.FS.realPath tree.opts.root
      Transaction.withSession root fun tx => Executables.build tx tree nodes
    catch error => return commandError cfg "EINSTALL" error.toString
  return .output "rebuilt dependencies successfully"

end Vnpm.RebuildCommand
