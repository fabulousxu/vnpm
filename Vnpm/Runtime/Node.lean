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

def localDateSlots : List (Option Int) → List Json → Option (List String)
  | [], [] => some []
  | none :: times, .null :: values => (localDateSlots times values).map ("" :: ·)
  | some _ :: times, .str s :: values => (localDateSlots times values).map (s :: ·)
  | _, _ => none

def localDateText (times : List (Option Int)) (values : List Json) : Option String :=
  (localDateSlots times values).map (String.intercalate ",")

/-- Date.toString depends on the installed timezone database and ICU names.
    Pass only epoch milliseconds or nulls in one batch, with no npm modules.
    Lean checks the resulting slots and joins the array. -/
def nodeLocalDates (ctx : Config.Context) (slots : List (Option Int)) : IO (Except String String) := do
  if ctx.nodeExe == (← IO.appPath).toString then return .error "Node executable not found"
  let input := Json.arr (slots.map fun v => (v.map (fun ms => Json.num ms)).getD .null)
  let script := "const times=JSON.parse(require('node:fs').readFileSync(0,'utf8'));" ++
    "process.stdout.write(JSON.stringify(times.map(t=>t===null?null:new Date(t).toString())))"
  try
    let output ← IO.Process.binOutput {
      cmd := ctx.nodeExe, inheritEnv := false
      args := #["--no-global-search-paths", "-e", script]
      env := #[("NODE_DISABLE_COMPILE_CACHE", some "1"), ("TZ", ctx.env.lookup "TZ")] }
      (some input.render.toUTF8)
    if output.exitCode != 0 then
      let detail := (String.fromUTF8? output.stderr).getD "Date conversion failed"
      return .error detail.trimAscii.toString
    let some text := String.fromUTF8? output.stdout | return .error "Invalid date response"
    let .ok (.arr values) := Json.parse text 2 | return .error "Invalid date response"
    let some joined := localDateText slots values | return .error "Invalid date response"
    return .ok joined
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
