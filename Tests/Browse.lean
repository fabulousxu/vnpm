import Vnpm.Proofs.Browse
import Vnpm.Commands.Browse
import Vnpm.Runtime.NodePath

namespace Tests.Browse

open Vnpm Vnpm.Lifecycle.Browse

-- test/lib/commands/edit.js "npm edit". The editor must see input.start.
-- The install hook must see input.end and execute inside the edited package.
private def editorHandoff : IO Unit := IO.FS.withTempDir fun home => do
  let pkg := home / "node_modules" / "p"
  IO.FS.createDirAll pkg
  IO.FS.writeFile (home / "package.json")
    r#"{"name":"app","version":"1.0.0","dependencies":{"p":"1"},"allowScripts":{"p":true}}"#
  IO.FS.writeFile (pkg / "package.json")
    r#"{"name":"p","version":"1.0.0","scripts":{"install":"test -f resumed && echo installed > rebuilt"}}"#
  IO.FS.writeFile (home / "editor") "test -f \"$1/paused\" && echo edited > \"$1/opened\"\n"
  let ctx : Config.Context := ⟨home.toString, home.toString, home.toString, ← Runtime.currentNode,
    [("HOME", home.toString), ("PATH", "/usr/bin:/bin")], []⟩
  let cfg := ({} : Config.Layers).set .cli {bindings := [
    ("editor", .text "/bin/sh editor"), ("script-shell", .text "/bin/sh")]}
  let events ← IO.mkRef ([] : List String)
  let pause : IO Unit := do
    events.modify (· ++ ["start"])
    IO.FS.writeFile (pkg / "paused") ""
  let resume : IO Unit := do
    unless (← IO.FS.readFile (pkg / "opened")) == "edited\n" do
      throw (IO.userError "editor did not run before input.end")
    events.modify (· ++ ["end"])
    IO.FS.writeFile (pkg / "resumed") ""
  let loaded : Runtime.Loaded := {
    ctx, config := cfg, paths := ⟨home.toString, (home / "prefix").toString⟩, terminal := ⟨pause, resume⟩}
  let some doc := CLI.lookupDoc? "" "edit" | throw (IO.userError "missing edit command")
  let result ← BrowseCommand.edit loaded doc ["p"]
  unless result.exitCode == 0 && result.stdout == "rebuilt dependencies successfully\n" &&
      (← events.get).take 2 == ["start", "end"] && (← IO.FS.readFile (pkg / "rebuilt")) == "installed\n" do
    throw (IO.userError ("editor terminal handoff and rebuild " ++ reprStr result))

private def failures : IO Unit := do
  -- test/lib/commands/explore.js "interactive tracks exit code". Preserve
  -- the rejected launch's code and message separately from the host status.
  let cfg : Config.Layers := {}
  for (code, msg, status, expected) in [
      ("33", "glorb", 33, 33), ("0", "glorb", 0, 1), ("EPROBLEM", "command failed", 0, 1)] do
    let original := {CLI.commandError cfg code msg with exitCode := status}
    unless BrowseCommand.exploreFailure cfg true (.internal original) == {original with exitCode := expected} do
      throw (IO.userError ("explore launch error " ++ code))
  let signal := Runtime.Script.Failure.signal "/p" "sh" "ls" "SIGPROBLEM"
  unless BrowseCommand.exploreFailure cfg true (.status "/p" "sh" "ls" 99) == {exitCode := 99} &&
      BrowseCommand.exploreFailure cfg true signal == {exitCode := 1} &&
      BrowseCommand.exploreFailure cfg false signal == signal.result cfg do
    throw (IO.userError "explore child exit or signal")
  let original := CLI.commandError cfg "" "plurple"
  let text := "npm error explore It doesn't look like pkg is installed.\n"
  unless BrowseCommand.exploreLoadError cfg "pkg" original == {original with stderr := text ++ original.stderr} do
    throw (IO.userError "explore lost the original package error")

def run : IO Unit := do
  editorHandoff
  failures
  let modules := "/proj/node_modules"
  for name in ["", ".", "/", "..", "p/../..", "a/..", "/a//..", "../.."] do
    if (explore "shell" [name]).isSome then throw (IO.userError "explore selected the modules root")
  let some selected := explore "sh" ["../../@scope/p"] | throw (IO.userError "explore root clamp")
  let some command := explore "sh" ["p"," \tcmd", "a b", "end\n"] | throw (IO.userError "explore command")
  let some white := explore "custom" ["p", ""] | throw (IO.userError "empty command")
  unless selected.directory.path modules == "/proj/node_modules/@scope/p" &&
      selected.command == "sh" && selected.interactive &&
      command.command == "cmd a b end" && !command.interactive &&
      white.command == "custom" && !white.interactive do
    throw (IO.userError "argument joining, fallback and interaction")
  for (name,expected) in [("p","p"), ("p/q","p/node_modules/q"), ("p/node_modules/q","p/node_modules/q"),
      ("@s/p/@a/q/r","@s/p/node_modules/@a/q/node_modules/r"),
      ("a/b/node_modules/c","a/node_modules/b/node_modules/node_modules/node_modules/c")] do
    unless (edit name).map (·.path modules) == some (modules ++ "/" ++ expected) do
      throw (IO.userError ("edit path " ++ name))
  for unsafeName in ["", ".", "..", "/", "/tmp/pkg", "../x", "p/../x", "a\x00b"] do
    if (edit unsafeName).isSome then throw (IO.userError "unsafe editor target")
  unless rebuild (.exited 0) && rebuild (.signaled 15) && !rebuild (.failed 2) && !rebuild (.exited 8) do
    throw (IO.userError "editor status to rebuild transition")
  IO.println "Explore command selection, scoped edit targets and editor failures passed."

end Tests.Browse
