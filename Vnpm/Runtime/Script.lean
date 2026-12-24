import Vnpm.Config.CI
import Vnpm.Runtime.Launcher
import Vnpm.Runtime.Posix
import Vnpm.Runtime.PackageFacts
import Vnpm.Runtime.Node
import Vnpm.Lifecycle.Shell
import Vnpm.CLI.ScriptLog

namespace Vnpm.Runtime.Script

open Lifecycle CLI Config

def load (cfg : Layers) (dir : String) : IO (Except Result Json) := do
  let pkg ← match ← readDocument cfg dir with
    | .error e => return .error e
    | .ok doc => pure doc.content
  return (← normalizeChecked dir pkg).mapError (commandError cfg "")

def diagnostic (text : String) : IO Unit := do
  if text.isEmpty then return
  let stream ← IO.getStderr
  stream.putStr text
  stream.flush

def standard (text : String) : IO Unit := do
  if text.isEmpty then return
  let stream ← IO.getStdout
  stream.putStr text
  stream.flush

inductive Caller where
  | npm
  | direct (notice : String → IO Unit)

/-- The direct Arborist CLI has no npm.config.load() export step. -/
def Caller.environment (caller : Caller) (loaded : Loaded) (bin command : String)
    (platform : Platform) : Environment :=
  match caller with
  | .npm => commandEnv loaded.ctx loaded.exportConfig loaded.config loaded.paths bin command platform
      (CI.agent loaded.ctx.env)
  | .direct _ => loaded.ctx.env

structure Session where
  command : String
  pending : IO.Ref String
  seen : IO.Ref (List String)
  base : IO.Ref (Option (Environment × Nat))
  delayed : Option (IO.Ref (Option Nat)) := none
  caller : Caller := .npm

def session (command : String) : IO Session := do
  return ⟨command, ← IO.mkRef "", ← IO.mkRef [], ← IO.mkRef none, none, .npm⟩

/-- Let transaction handlers unwind before reproducing a fatal child signal. -/
def withCleanup (state : Session) (work : Session → IO α) (reifying := false) : IO α := do
  if state.delayed.isSome then return ← work state
  let signal ← IO.mkRef none
  try work {state with delayed := some signal}
  finally
    if let some number ← signal.get then
      unless reifying && Lifecycle.Process.trapped number do Posix.propagate number

private def announce (state : Session) (cfg : Layers) (line : String) : IO Unit := do
  if let .direct notice := state.caller then return ← notice line
  unless ["verbose", "silly"].contains (cfg.string "loglevel") do
    if (← state.seen.get).contains line then return
    state.seen.modify (line :: ·)
  diagnostic (ScriptLog.notice cfg line)

def environment (loaded : Loaded) (state : Session) : IO (Except Result Environment) := do
  if let some (e,_) ← state.base.get then return .ok e
  let facts ← match ← nodeInfo loaded.ctx with
    | .error why => return .error (commandError loaded.config "" why)
    | .ok facts => pure facts
  let platform := { node := facts.versions.text "node", os := facts.platform, arch := facts.arch : Platform }
  let npmBin ← match state.caller with
    | .npm => Launcher.scriptEntry loaded.ctx.appRoot
    | .direct _ => pure ""
  let env := state.caller.environment loaded npmBin state.command platform
  state.base.set (some (env,facts.parallelism))
  return .ok env

inductive Failure where
  | internal (error : Result)
  | missing (dir shell : String)
  | status (dir shell command : String) (code : UInt32)
  | signal (dir shell command sig : String)

def Failure.result (cfg : Layers) : Failure → Result
  | .internal r => r
  | .missing dir shell => ScriptLog.missing cfg dir shell
  | .status dir shell cmd code => ScriptLog.failure cfg dir shell cmd code
  | .signal dir shell cmd sig => ScriptLog.signalFailure cfg dir shell cmd sig

def shellName (cfg : Layers) :=
  let shell := cfg.string "script-shell"
  if shell.isEmpty then "sh" else shell

def spawn (cfg : Layers) (inv : Invocation) (env : Environment)
    (restart := false) (delayed : Option (IO.Ref (Option Nat)) := none) : IO (Except Failure Unit) := do
  let shell := shellName cfg
  -- The built-in restart delegates to this executable. Never depend on a
  -- system npm. The public lifecycle script and notice retain their spelling.
  let command := if restart then "npm() { \"$npm_execpath\" \"$@\"; }; " ++ inv.command else inv.command
  if shell.contains '\x00' || command.contains '\x00' ||
      env.any (fun (k,v) => k.contains '\x00' || k.contains '=' || v.contains '\x00') then
    return .error (.internal (commandError cfg "" "Invalid script or environment variable"))
  match ← Posix.run inv.dir shell ["-c",command] env with
  | .exited 0 => return .ok ()
  | .exited code => return .error (.status inv.dir shell inv.command code.toUInt32)
  | .failed 2 => return .error (.missing inv.dir shell)
  | .failed errno => return .error (.internal (commandError cfg "ESPAWN" s!"spawn {shell}: errno {errno}"))
  | .signaled number =>
    -- Node ignores SIGPIPE, so the CLI handles this rejection as an
    -- ordinary signal error. Fatal signals must survive to the caller.
    if number != 13 then
      match delayed with
      | none => Posix.propagate number
      | some pending => pending.set (some number)
    return .error (.signal inv.dir shell inv.command (Lifecycle.Process.signalName number))

/-- The run command may supply a validated node-gyp path. Updating this
    field retains its original position in the environment. -/
def processEnv (inv : Invocation) (root : String) (base : Environment) (nodeGyp : String) :
    Environment :=
  let env := inv.env root base
  if nodeGyp.isEmpty || nodeGyp == Path.absolute root "node_modules/node-gyp/bin/node-gyp.js"
    then env else Environment.ordered env [("npm_config_node_gyp",nodeGyp)]

/-- Lifecycle commands inherit the terminal. Flush notices before starting
    the process so child diagnostics and CLI messages retain their order. -/
def invoke (loaded : Loaded) (state : Session) (dir : String) (pkg : Json)
    (event : String) (cmd : Json) (args : List String := []) (extra : Environment := [])
    (restart := false) (nodeGyp := "") (bins : List String := []) : IO (Except Failure Unit) := do
  let cfg := loaded.config
  let label := pkg.text "_id"
  announce state cfg (if label.isEmpty then event else label ++ " " ++ event)
  let .str script := cmd | return .error (.internal (commandError cfg "" "cmd.trim is not a function"))
  let display := script.trimAscii.toString ++ " " ++ String.intercalate " " args
  announce state cfg display.trimAscii.toString
  let env ← match ← environment loaded state with
    | .ok env => pure env
    | .error err => return .error (.internal err)
  let inv : Invocation := { dir, pkg, event, script, args, extra, bins }
  let env := processEnv inv loaded.ctx.appRoot env nodeGyp
  loaded.terminal.during do
    let result ← spawn cfg inv env restart state.delayed
    -- input.end flushes pending JSON output at the end of the first
    -- foreground script before resuming the progress interval.
    standard (← state.pending.swap "")
    return result

def run (loaded : Loaded) (state : Session) (dir : String) (pkg : Json)
    (event : String) (cmd : Json) (args : List String := []) (extra : Environment := []) :
    IO (Except Result Unit) := do
  return (← invoke loaded state dir pkg event cmd args extra).mapError (Failure.result loaded.config)

end Vnpm.Runtime.Script
