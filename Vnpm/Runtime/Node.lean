import Vnpm.Config.Input
import Vnpm.Data.Json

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

/-- Date.toString uses the Node runtime's timezone database and ICU names.
    Only a parsed epoch millisecond integer is passed to the fixed script. -/
def nodeLocalDate (ctx : Config.Context) (ms : Int) : IO (Except String String) := do
  if ctx.nodeExe == (← IO.appPath).toString then return .error "Node executable not found"
  try
    let output ← IO.Process.output {
      cmd := ctx.nodeExe, inheritEnv := false
      args := #["--no-global-search-paths", "--print",
        "new Date(Number(process.argv[1])).toString()", "--", toString ms]
      env := #[("NODE_DISABLE_COMPILE_CACHE", some "1"), ("TZ", ctx.env.lookup "TZ")] }
    if output.exitCode != 0 then return .error output.stderr.trimAscii.toString
    return .ok output.stdout.trimAscii.toString
  catch e => return .error e.toString

structure NodeInfo where
  versions : Json
  builtins : List String
  platform : String
  arch : String
  parallelism : Nat

/-- Only runtime metadata crosses this boundary. The program is constant,
    never includes package data, and runs without the project environment. -/
def nodeInfo (ctx : Config.Context) : IO (Except String NodeInfo) := do
  if ctx.nodeExe == (← IO.appPath).toString then return .error "Node executable not found"
  let script := "JSON.stringify({versions:process.versions,platform:process.platform,arch:process.arch," ++
    "builtins:require('node:module').builtinModules,parallelism:require('node:os').availableParallelism()})"
  try
    let output ← IO.Process.output {
      cmd := ctx.nodeExe, args := #["--no-global-search-paths", "--print", script], inheritEnv := false
      env := #[("NODE_DISABLE_COMPILE_CACHE", some "1")] }
    if output.exitCode != 0 then return .error output.stderr.trimAscii.toString
    let .ok data := Json.parse output.stdout | return .error "Invalid Node runtime metadata"
    let versions := data.get "versions"
    let builtins := (data.get "builtins").items.filterMap Json.string?
    if (versions.text "node").isEmpty || builtins.isEmpty then
      return .error "Incomplete Node runtime metadata"
    let cpus := (data.get "parallelism").render.toNat?.getD 1
    return .ok ⟨versions, builtins, data.text "platform", data.text "arch", cpus⟩
  catch e => return .error e.toString

end Vnpm.Runtime
