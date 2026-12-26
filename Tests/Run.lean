import Vnpm.CLI.Run
import Vnpm.Proofs.Run
import Vnpm.Lifecycle.Shell
import Vnpm.Config.WindowsShell

namespace Tests.Run

open Vnpm Lifecycle.Run

private def shellDefaults : IO Unit := do
  -- test/lib/utils/is-windows.js plus the two Windows env cases in run.js.
  for value in ["MINGW32", "MINGW64", "UCRT64", "CLANG32", "CLANG64", "CLANGARM64"] do
    unless Config.isGitBashMsystem value && !Config.isWindowsShell true [("MSYSTEM", value)] do
      throw (IO.userError ("Git Bash MSYSTEM " ++ value))
  for value in ["MSYS", "nogmingw", "", "mingw64", "UCRT64 ", "CLANG"] do
    if Config.isGitBashMsystem value || !Config.isWindowsShell true [("MSYSTEM", value)] then
      throw (IO.userError ("unexpected Git Bash MSYSTEM " ++ value))
  let args := ["first", "second"]
  for (windows, env, expected) in [
      (false, [], "env"), (true, [], "SET"), (true, [("TERM", "cygwin")], "env"),
      (true, [("MSYSTEM", "UCRT64")], "env"), (true, [("MSYSTEM", "nogmingw")], "SET"),
      (true, [("msystem", "CLANGARM64")], "env"), (true, [("term", "CYGWIN")], "SET")] do
    let shell := Config.isWindowsShell windows env
    unless plan [] "env" [] false false shell == some [⟨"env",expected,[],false⟩] &&
        plan [("env","")] "env" args false false shell == some [⟨"env",expected,args,false⟩] &&
        plan [("env","custom")] "env" args false false shell == some [⟨"env","custom",args,false⟩] do
      throw (IO.userError ("run env selection " ++ reprStr env))
  let base := Json.obj [("name", .str "x"), ("version", .str "1.2.3")]
  for (input, expected) in [(base, "SET"), (base.set "scripts" (.obj [("env", .str "hello")]), "hello")] do
    let pkg := Package.Normalize.withBins input
    let some [step] := plan (entries pkg) "env" [] false false (Config.isWindowsShell true []) |
      throw (IO.userError "expected one Windows env event")
    let inv : Lifecycle.Invocation :=
      {dir := "/app", pkg, event := step.event, script := step.script, args := step.args}
    unless pkg.text "_id" == "x@1.2.3" && step.args.isEmpty && inv.command == expected &&
        inv.assignments "/npm" == [("npm_package_name","x"), ("npm_package_version","1.2.3"),
          ("npm_package_json","/app/package.json"), ("npm_lifecycle_event","env"),
          ("npm_lifecycle_script",expected), ("npm_config_node_gyp","/npm/node_modules/node-gyp/bin/node-gyp.js")] do
      throw (IO.userError ("Windows env invocation " ++ reprStr inv))

def run : IO Unit := do
  shellDefaults
  let paths := ({} : Config.Layers).set .user
    {bindings := [("node-gyp",.array [.str "/app/local",.str "/app/second"])]}
  unless CLI.Run.nodeGyp paths == "/app/local,/app/second" do
    throw (IO.userError "joined node-gyp paths")
  let scripts := [("pretest","echo pre"),("test","echo test"),("posttest","echo post"),
    ("restart",""),("preonly","pre"),("postonly","post")]
  let args := ["a b","--flag","'"]
  let test : Step := ⟨"test","echo test",args,false⟩
  -- test/lib/commands/run.js, run pre/post hooks and ignoreScripts.
  unless plan scripts "test" args false false == some [⟨"pretest","echo pre",[],false⟩,
      test,⟨"posttest","echo post",[],false⟩] &&
      plan scripts "test" args true true == some [test] &&
      plan scripts "only" args false true == some [] &&
      plan scripts "only" args false false == none do
    throw (IO.userError "explicit event, hook arguments or missing command")
  unless plan scripts "restart" args false false == some [⟨"restart",restartScript,args,true⟩] &&
      plan scripts "env" args false true == some [⟨"env","env",args,false⟩] &&
      plan [("restart","custom")] "restart" args false true == some [⟨"restart","custom",args,false⟩] do
    throw (IO.userError "incorrect lifecycle defaults")
  let pkg := Json.obj [("name",.str "app"),("scripts",.obj [("test",.str "node t"), ("tape",.str "tape")])]
  unless CLI.Run.listing {} pkg none true ==
      "Lifecycle scripts included in app:\n  test\n    node t\navailable via `npm run`:\n  tape\n    tape\n" &&
      (CLI.Run.missing pkg "tapez" true).contains "npm run tape #" do
    throw (IO.userError "run formatting and suggestions")
  IO.println "Explicit events, missing scripts, pre/post arguments and built-in defaults passed."

end Tests.Run
