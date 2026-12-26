import Vnpm.CLI.Dispatch

namespace Tests.Loading

open Vnpm Config Runtime

private def check (ok : Bool) (message : String) : IO Unit :=
  unless ok do throw (IO.userError ("basic loading: " ++ message))

-- test/lib/npm.js "basic loading". Observe the same loaded config before
-- and after a layer change, without a second load or a second install.
private def paths (first : Loaded) : IO Unit := do
  let loc := first.paths.localPrefix
  let sys := first.paths.globalPrefix
  check (loc != sys && first.prefixPath == loc && !first.config.isGlobal &&
    first.moduleDir false == loc ++ "/node_modules" &&
    first.binPath false == loc ++ "/node_modules/.bin" && first.binPath false != sys ++ "/bin")
    "expected local selection"
  for forced in [[("global", Value.flag true)], [("location", Value.text "global")]] do
    let cli := first.config.atSource .cli
    let cfg := first.config.set .cli {cli with bindings := forced ++ cli.bindings}
    let loaded := {first with config := cfg}
    check (cfg.isGlobal && loaded.prefixPath == sys && loaded.prefixPath != first.prefixPath &&
      loaded.moduleDir false == sys ++ "/lib/node_modules" && loaded.moduleDir false != first.moduleDir false &&
      loaded.binPath false == sys ++ "/bin" && loaded.binPath false != first.binPath false)
      "expected POSIX global prefix, bin and dir"
    let win := {loaded with paths := ⟨"C:\\project","D:\\global"⟩}
    check (win.prefixPath == "D:\\global" && win.binPath true == "D:\\global" &&
      win.moduleDir true == "D:\\global\\node_modules") "expected Windows global bin and dir"
    let localWin := {first with paths := win.paths}
    check (localWin.binPath true == "C:\\project\\node_modules\\.bin" &&
      localWin.moduleDir true == "C:\\project\\node_modules") "expected Windows local bin and dir"

def run : IO Unit := IO.FS.withTempDir fun dir => do
  let cwd := dir / "prefix"
  IO.FS.createDirAll (cwd / "node_modules")
  let cache := (dir / "cache").toString
  let sys := (dir / "global").toString
  let ctx : Context := {
    cwd := cwd.toString, home := (dir / "home").toString, nodeExe := ← Runtime.currentNode
    appRoot := (dir / "app").toString, env := [("PREFIX",sys),("npm_config_cache",cache)] }
  let .ok (args, _) := CLI.Argv.parseTraced ["--timing=true"] | throw (IO.userError "timing option")
  let .ok loaded ← Runtime.load ctx args | throw (IO.userError "config did not load")
  let overview := CLI.overview loaded
  check (loaded.paths == ⟨cwd.toString,sys⟩ && loaded.config.get "force" == some (.flag false) &&
    loaded.config.string "cache" == cache && loaded.config.flag "timing" &&
    loaded.config.flattenFailure.isNone && loaded.flattenStart ≤ loaded.flattenEnd &&
    overview.exitCode == 0 && overview.stdout.contains "Usage:" && overview.stderr.isEmpty &&
    loaded.lockfileVersion == 2) "loaded config, cache, usage or getter"
  paths loaded
  IO.println "Loaded paths, selection changes, lockfile getter and Windows path rules passed."

end Tests.Loading
