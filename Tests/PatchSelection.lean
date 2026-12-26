import Vnpm.Proofs.PatchSelection
import Vnpm.Runtime.PatchEdit

namespace Tests.PatchSelection

open Vnpm Vnpm.Runtime Patch.Selection Resolver.Patches

-- test/lib/utils/cli-only-flag.js. InstallTree and Reify read the CLI layer
-- directly. A resolved true value in another layer must remain invisible there.
def cliOnlyFlags : IO Unit := do
  let empty : Config.Layers := {}
  let allow := "allow-unused-patches"
  let ignore := "ignore-patch-failures"
  for key in [allow, ignore] do
    let layer : Config.Layer := {bindings := [(key, .flag true)]}
    for src in [Config.Source.env, .project, .user, .global, .defaults] do
      let cfg := empty.set src layer
      unless cfg.find key == some (src, .flag true) && cfg.read .cli key == none do
        throw (IO.userError s!"{key} resolved from {src.label} as a command-line option")
    unless (empty.set .cli layer).read .cli key == some (.flag true) do
      throw (IO.userError s!"missing explicit flag {key}")
  let cfg := (empty.set .project {bindings := [(ignore, .flag true)]}).set .cli
    {bindings := [(allow, .flag true)]}
  unless cfg.read .cli allow == some (.flag true) && cfg.read .cli ignore == none &&
      cfg.find ignore == some (.project, .flag true) do
    throw (IO.userError "mixed patch option sources")

def run : IO Unit := do
  cliOnlyFlags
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
