import Vnpm.Runtime.Node
import Vnpm.Lifecycle.Shell
import Vnpm.CLI.ScriptLog

namespace Vnpm.Runtime.Script

open Lifecycle CLI Config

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

structure Session where
  command : String
  seen : IO.Ref (List String)
  base : IO.Ref (Option Environment)

def session (command : String) : IO Session := do
  return ⟨command, ← IO.mkRef [], ← IO.mkRef none⟩

private def announce (state : Session) (cfg : Layers) (line : String) : IO Unit := do
  unless ["verbose", "silly"].contains (cfg.string "loglevel") do
    if (← state.seen.get).contains line then return
    state.seen.modify (line :: ·)
  diagnostic (ScriptLog.notice cfg line)

def environment (loaded : Loaded) (state : Session) : IO (Except Result Environment) := do
  let cfg := loaded.config
  if let some e ← state.base.get then return .ok e
  let facts ← match ← nodeInfo loaded.ctx with
    | .error why => return .error (commandError cfg "" why)
    | .ok facts => pure facts
  let platform := { node := facts.versions.text "node", os := facts.platform, arch := facts.arch : Platform }
  let npmBin := (← IO.appPath).toString
  let env := commandEnv loaded.ctx loaded.exportConfig cfg loaded.paths npmBin state.command platform
  state.base.set (some env)
  return .ok env

private def spawn (cfg : Layers) (inv : Invocation) (env : Environment) :
    IO (Except Result UInt32) := do
  let shell := cfg.string "script-shell" "sh"
  if shell.contains '\x00' || inv.command.contains '\x00' ||
      env.any (fun (k,v) => k.contains '\x00' || k.contains '=' || v.contains '\x00') then
    return .error (commandError cfg "" "Invalid script or environment variable")
  let args : IO.Process.SpawnArgs := {
    cmd := shell, args := #["-c", inv.command],
    cwd := some inv.dir, inheritEnv := false, env := (env.map fun (k,v) => (k, some v)).toArray }
  match ← (IO.Process.spawn args).toBaseIO with
  | .error (.noFileOrDirectory ..) => return .error (ScriptLog.missing cfg inv.dir shell)
  | .error err => return .error (commandError cfg "" err.toString)
  | .ok child => return .ok (← child.wait)

/-- Lifecycle commands inherit the terminal. Flush notices before starting
    the process so child diagnostics and CLI messages retain their order. -/
def run (loaded : Loaded) (state : Session) (dir : String) (pkg : Json)
    (event : String) (cmd : Json) (args : List String := []) (extra : Environment := [])
    (shellOut := false) : IO (Except Result Unit) := do
  let cfg := loaded.config
  let label := pkg.text "_id"
  announce state cfg (if label.isEmpty then event else label ++ " " ++ event)
  let .str script := cmd | return .error (commandError cfg "" "cmd.trim is not a function")
  let display := script.trimAscii.toString ++ " " ++ String.intercalate " " args
  announce state cfg display.trimAscii.toString
  let env ← match ← environment loaded state with
    | .ok env => pure env
    | .error err => return .error err
  let inv : Invocation := { dir, pkg, event, script, args, extra }
  match ← spawn cfg inv (inv.env loaded.ctx.appRoot env) with
  | .error err => return .error err
  | .ok status =>
    if status == 0 then return .ok ()
    if shellOut then return .error { exitCode := status }
    return .error (ScriptLog.failure cfg dir (cfg.string "script-shell" "sh") inv.command status)

end Vnpm.Runtime.Script
