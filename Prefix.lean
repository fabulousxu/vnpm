import Vnpm.Runtime.Config
import Vnpm.Runtime.Launcher

open Vnpm

/-- Internal helper for npm-prefix.js and npm-shim.js. Configuration
    discovery never takes command-line options from the child command. -/
def main (args : List String) : IO UInt32 := do
  let ctx ← Runtime.context
  match ← Runtime.load ctx {} with
  | .error issue =>
    IO.eprintln ("Error: " ++ issue.message)
    return 1
  | .ok loaded =>
    if let ["--select", name] := args then
      let target ← Runtime.Launcher.resolve loaded.config loaded.paths ctx.appRoot (CLI.Launcher.program name)
      IO.println (Json.quote target)
    else
      IO.println loaded.paths.globalPrefix
    return 0
