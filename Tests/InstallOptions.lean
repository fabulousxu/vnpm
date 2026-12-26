import Vnpm.Commands.Link
import Vnpm.Commands.List
import Vnpm.Proofs.LinkScripts
import Vnpm.CLI.Handler
import Vnpm.CLI.Usage

namespace Tests.InstallOptions

open Vnpm CLI Runtime System

private def grants : Json.Fields := [("canvas", .bool true)]

private def manifest (project : FilePath) (policy : Option Bool := none) : IO Unit := do
  IO.FS.createDirAll project
  let fields := [("name", Json.str "host"), ("version", .str "1.0.0")]
  let extra := policy.toList.map fun b => ("allowScripts", Json.obj [("canvas", .bool b)])
  IO.FS.writeFile (project / "package.json") (Json.obj (fields ++ extra)).render

private def loadOptions (root project : FilePath) (name : String)
    (extra : Config.Bindings := []) : IO (Loaded × CommandDoc) := do
  let ctx : Config.Context := {
    cwd := project.toString, home := (root / "home").toString
    appRoot := (root / "npm").toString, nodeExe := ← Runtime.currentNode
    env := [("PREFIX", (root / "global").toString)] }
  let options := extra ++ [("offline", .flag true), ("audit", .flag false),
    ("cache", .text (root / "cache").toString), ("userconfig", .text (root / "home/.npmrc").toString),
    ("globalconfig", .text (root / "global/etc/npmrc").toString)]
  let loaded ← match ← Runtime.load ctx {positional := [name], options} with
    | .error e => throw (IO.userError e.message)
    | .ok loaded => pure loaded
  let some doc := lookupDoc? "" name | throw (IO.userError s!"unknown command {name}")
  unless loaded.config.flag "offline" && !loaded.config.flag "audit" &&
      loaded.paths.localPrefix == project.toString do
    throw (IO.userError s!"unexpected fixture paths for {name}: {repr loaded.paths}")
  return (loaded, doc)

private def prepared (root : FilePath) (name : String) (args : List String := [])
    (extra : Config.Bindings := []) : IO Reify.Context := do
  let (loaded, doc) ← loadOptions root (root / "project") name extra
  unless handler? doc.path == some .install do throw (IO.userError s!"not an install command: {name}")
  let job ← match ← Reify.prepare loaded doc args with
    | .error err => throw (IO.userError s!"{name} prepare failed: {repr err}")
    | .ok job => pure job
  match ← Reify.configure job with
  | .error err => throw (IO.userError s!"{name} policy failed: {repr err}")
  | .ok job => return job

-- test/lib/commands/install.js #8 and update.js #1, #2, #4. The
-- constructor name asserted by JS in #1 has no counterpart in Lean.
private def requests (root : FilePath) : IO Unit := do
  let cwd := (root / "project").toString
  let install ← prepared root "install"
  unless install.loaded.ctx.cwd == cwd && install.config.graph.root == cwd &&
      install.change.add.isEmpty && !install.cfg.isGlobal do
    throw (IO.userError "install should not request the current directory")
  let explicit ← prepared root "install" [".", cwd, "ipt"]
  unless explicit.change.add == ["ipt"] do throw (IO.userError "install filtered the wrong argument")
  let all ← prepared root "update"
  unless all.config.graph.root == cwd && !all.settings.save && all.cfg.flag "save" &&
      all.change.workspaces.isEmpty && all.change.updateAll && all.change.update.isEmpty do
    throw (IO.userError "default update request")
  let one ← prepared root "update" ["ipt"] [("save", .flag true)]
  unless one.settings.save && !one.change.updateAll && one.change.update == ["ipt"] do
    throw (IO.userError "update --save ipt")
  let system ← prepared root "update" [] [("global", .flag true)]
  unless system.config.graph.global && system.loaded.paths.globalPrefix == (root / "global").toString &&
      system.config.graph.root == (root / "global/lib").toString && system.change.updateAll do
    throw (IO.userError "global update path")

-- test/lib/commands/prune.js #1. Observe actual removal and the tree
-- returned by Reify.finish, then pass that same value on to report.
private def prune (root : FilePath) : IO Unit := do
  let dir := root / "project"
  let stale := dir / "node_modules/stale"
  IO.FS.createDirAll stale
  IO.FS.writeFile (stale / "package.json") "{\"name\":\"stale\",\"version\":\"1.0.0\"}"
  let job ← prepared root "prune"
  unless job.config.graph.root == dir.toString && job.settings.pruneAll && !job.dry do
    throw (IO.userError "missing prune options")
  let result ← match ← Reify.reify job with
    | .error err => throw (IO.userError s!"prune failed: {repr err}")
    | .ok result => pure result
  let some host := result.tree.node? "" | throw (IO.userError "missing final prune tree")
  let report ← Reify.report job result
  unless report.exitCode == 0 && host.path == dir.toString && host.pkg.text "name" == "host" &&
      (result.tree.node? "node_modules/stale").isNone && !(← stale.pathExists) &&
      !result.plan.changes.isEmpty do
    throw (IO.userError s!"prune did not publish its final tree: {repr report}")

-- update.js #6, uninstall.js #9, dedupe.js #3 and prune.js #2.
private def executionPolicy (root : FilePath) : IO Unit := do
  for name in ["update", "uninstall", "dedupe", "prune"] do
    let args := if name == "uninstall" then ["canvas"] else []
    let job ← prepared root name args
    unless job.change.remove == args && job.access.grants.entries == grants &&
        (job.access.build job.cfg).entries == grants && (job.access.options job.cfg).entries == grants do
      throw (IO.userError s!"project policy lost in {name}")

-- link.js #14–17. Intercept the execution boundary, after real path
-- selection, manifest loading, missing-name lookup and policy resolution.
private def linkJobs (loaded : Loaded) (doc : CommandDoc) (args : List String) :
    IO (List Reify.Context) := do
  let jobs ← IO.mkRef #[]
  let result ← LinkCommand.runWith (fun job => do
    let .ok configured ← Reify.configure job | throw (IO.userError "link configuration")
    jobs.modify (·.push configured)
    return {}) loaded doc args
  unless result.exitCode == 0 do throw (IO.userError s!"link request failed: {repr result}")
  return (← jobs.get).toList

private def namedLink (root : FilePath) : IO Unit := do
  let (loaded, doc) ← loadOptions root (root / "project") "link"
  let modules := root / "global/lib/node_modules"
  IO.FS.createDirAll modules
  let [first, last] ← linkJobs loaded doc ["canvas"] |
    throw (IO.userError "a missing named link requires two calls")
  unless first.cfg.isGlobal && first.change.add == ["canvas"] && first.access.preflight &&
      !last.cfg.isGlobal && last.change.add == ["file:" ++ (modules / "canvas").toString] do
    throw (IO.userError "link did not request global installation before local linking")
  for job in [first, last] do
    unless job.access.grants.entries == grants && (job.access.build job.cfg).entries == grants do
      throw (IO.userError "lost the project policy in one phase of link")

private def strictLink (root : FilePath) (alias : Bool) : IO Unit := do
  let real := if alias then root / "other/real-prefix" else root / "project"
  let project := if alias then root / "alias" else real
  if alias then
    manifest real
    symlink "./other/real-prefix" project
  let options : Config.Bindings := [("strict-allow-scripts", .flag true)]
  let (loaded, doc) ← loadOptions root project "link"
    (if alias then ("prefix", .text project.toString) :: options else options)
  let [job] ← linkJobs loaded doc [] | throw (IO.userError "bare link should execute once")
  let build := job.access.build job.cfg
  let owners := if alias then [project.toString, real.toString] else [project.toString]
  unless loaded.paths.localPrefix == project.toString && job.change.add == ["file:" ++ project.toString] &&
      job.cfg.isGlobal && build.strict && build.reviewOnly == some (if alias then [] else grants) &&
      build.entries.isEmpty && build.owners == owners do
    throw (IO.userError s!"strict bare link lost policy or owner paths: {repr build.owners}")

-- ll.js #1 sets long even when an explicit false was supplied.
private def listing (root : FilePath) : IO Unit := do
  let (loaded, doc) ← loadOptions root (root / "project") "ll" [("long", .flag false)]
  let cfg := ListCommand.configure loaded.config doc.path
  let opts := ListCommand.options cfg ["pkg"] []
  unless handler? doc.path == some .listing && cfg.read .cli "long" == some (.flag true) &&
      cfg.flag "long" && opts.args == ["pkg"] && !(ListCommand.configure loaded.config "ls").flag "long" do
    throw (IO.userError "ll failed to set long and forward pkg to ls")

def run : IO Unit := IO.FS.withTempDir fun base => do
  let root ← IO.FS.realPath base
  manifest (root / "project")
  requests root
  listing root
  prune root
  manifest (root / "project") (some true)
  executionPolicy root
  namedLink root
  strictLink root false
  strictLink root true
  IO.println "Install, update, prune, uninstall, dedupe, link and ll command options passed."

end Tests.InstallOptions
