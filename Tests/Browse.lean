import Vnpm.Proofs.Browse

namespace Tests.Browse

open Vnpm Vnpm.Lifecycle.Browse

def run : IO Unit := do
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
