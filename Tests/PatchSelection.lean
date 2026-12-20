import Vnpm.Proofs.PatchSelection
import Vnpm.Runtime.PatchEdit

namespace Tests.PatchSelection

open Vnpm Vnpm.Runtime Patch.Selection Resolver.Patches

def run : IO Unit := do
  let s := selector "@org/pkg@^1" (.str "patches/@org/pkg@1.0.0.patch")
  let versions := ["1.6.0","1.2.3","1.7.0-beta.1","2.0.0","1.7.0","1.0.0"]
  unless highest s versions == some "1.7.0" && baseline (s.path.string?.getD "") == some "1.0.0" do
    throw (IO.userError "patch range selected the wrong release")
  let .ok "2.0.0" := onto s none "v2.0.0" | throw (IO.userError "explicit patch version")
  let .error e := onto s none "" | throw (IO.userError "missing lock accepted")
  unless e.code == "EPATCHSTALE" do throw (IO.userError "wrong stale error")
  let flags : Config.Layer := {bindings := [("edit-dir",.text "edit"),("ignore-existing",.flag true)]}
  let cfg : Config.Layers := {}
  unless PatchEdit.canReplace (cfg.set .cli flags) && !PatchEdit.canReplace (cfg.set .project flags) &&
      !PatchEdit.canReplace (cfg.set .env flags) do throw (IO.userError "ambient edit directory deletion")
  IO.println "Patch baseline, range selection, explicit target and directory replacement policy passed."

end Tests.PatchSelection
