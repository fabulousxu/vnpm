import Vnpm.Config.Input

namespace Vnpm.Runtime

/-- Query the local Node runtime only for output that depends on Node itself.
    The selected executable is an environmental assumption. Do not inherit NODE_OPTIONS. -/
def nodeVersion (ctx : Config.Context) : IO (Except String String) := do
  if ctx.nodeExe == (← IO.appPath).toString then return .error "Node executable not found"
  try
    let output ← IO.Process.output {
      cmd := ctx.nodeExe, args := #["--version"], inheritEnv := false
      env := #[("NODE_DISABLE_COMPILE_CACHE", some "1")] }
    if output.exitCode != 0 then return .error ("node --version: " ++ output.stderr.trimAscii.toString)
    return .ok output.stdout.trimAscii.toString
  catch e => return .error e.toString

end Vnpm.Runtime
