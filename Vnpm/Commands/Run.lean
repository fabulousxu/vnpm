import Vnpm.Runtime.DevEngines
import Vnpm.CLI.Run
import Vnpm.CLI.Display
import Vnpm.Runtime.Script
import Vnpm.Runtime.PackageFacts

namespace Vnpm.RunCommand

open Config CLI Vnpm.Runtime

private def load (cfg : Layers) (dir : String) : IO (Except Result Json) := do
  let pkg ← match ← readDocument cfg dir with
    | .error e => return .error e
    | .ok doc => pure doc.content
  if !Package.Update.truthy pkg then return .error (commandError cfg "" "Can not normalize without content")
  match pkg with
  | .arr _ | .obj _ => return .ok (← normalizedPackage dir pkg)
  | _ => return .error (commandError cfg ""
      ("Cannot use 'in' operator to search for 'bundleDependencies' in " ++ Inspect.asString pkg))

private def badScripts := "Cannot convert undefined or null to object"

def list (loaded : Loaded) (items : List Target) : IO Result := do
  let cfg := loaded.config
  let mut data := #[]
  for item in items do
    let pkg ← match ← load cfg item.path with
      | .ok pkg => pure pkg
      | .error e => return e
    let scripts := pkg.get "scripts" (.obj [])
    if scripts == .null then return commandError cfg "" badScripts
    if cfg.string "loglevel" == "silent" then continue
    if cfg.flag "json" then
      data := data.push <| match item.workspace with
        | some name => Json.obj [(name,scripts)]
        | none => scripts
    else
      let last := items.getLast?.any (·.path == item.path)
      Script.standard (Display.format (CLI.Run.listing cfg pkg item.workspace last))
  if cfg.flag "json" && cfg.string "loglevel" != "silent" then
    match CLI.Run.buffer data.toList with
    | .ok out => return .output (out.render "  ")
    | .error msg => return commandError cfg "" msg
  return {}

def failure (cfg : Layers) (item : Target) (pkg : Json) (name : String) (last : Bool)
    (e : Script.Failure) : Result := Id.run do
  if item.workspace.isNone then
    if let .status _ _ _ code := e then return CLI.Run.shellStatus cfg code
    return e.result cfg
  let member := CLI.Run.memberError cfg pkg item.path name last
  let line := ScriptLog.line cfg "error"
  match e with
  | .status dir shell cmd code =>
    let pre := ScriptLog.line cfg "error" "code" (toString code) true ++ line "path" dir
    let msg := logLines cfg "error" "command failed" ++ line "command" (shell ++ " -c " ++ redact cmd)
    return {exitCode := code, stderr := member pre msg}
  | .signal dir shell cmd sig =>
    let msg := logLines cfg "error" "command failed" ++ line "signal" sig ++
      line "command" (shell ++ " -c " ++ redact cmd)
    return {exitCode := 1, stderr := member (line "path" dir) msg}
  | .missing dir shell =>
    let pre := line "code" "ENOENT" ++ line "syscall" ("spawn " ++ shell) ++ line "path" dir ++
      ScriptLog.line cfg "error" "errno" "-2" true
    let msg := line "enoent" ("spawn " ++ shell ++ " ENOENT") ++
      line "enoent" "This is related to npm not being able to find a file." ++ line "enoent" ""
    return {exitCode := 254, stderr := member pre msg}
  | .internal err => return {exitCode := err.exitCode, stderr := member "" err.stderr}

private def one (loaded : Loaded) (session : Script.Session) (item : Target)
    (pkg : Json) (name : String) (args : List String) (last : Bool) : IO Result := do
  let cfg := loaded.config
  let missing := fun (text : String) =>
    if item.workspace.isNone then commandError cfg "" text
    else { exitCode := 1, stderr := CLI.Run.memberError cfg pkg item.path name last "" (logLines cfg "error" text) }
  if pkg.get? "scripts" == some .null then
    if ["env","restart"].contains name then
      return missing ("Cannot read properties of null (reading '" ++ name ++ "')")
    return missing badScripts
  let some steps := Lifecycle.Run.plan (Lifecycle.Run.entries pkg) name args
      (cfg.flag "ignore-scripts") (cfg.flag "if-present") |
    return missing (CLI.Run.missing pkg name (item.workspace.isSome && item.path != loaded.paths.localPrefix))
  for step in steps do
    if step.script.isEmpty then continue
    let r ← Script.invoke loaded session item.path pkg step.event (.str step.script) step.args
      (restart := step.restart) (nodeGyp := cfg.string "node-gyp")
    if let .error err := r then return failure cfg item pkg name last err
  return {}

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  -- test, start, stop and restart enter run through a nested npm.exec().
  if doc.path != "run" then
    let review ← Runtime.DevEngines.before loaded
    if review.exitCode != 0 then return review
    Script.diagnostic review.stderr
  let items ← match ← targets loaded with
    | .error err => return err
    | .ok targets => pure targets
  let args := if doc.path == "run" then args else doc.path :: args
  let name :: rest := args | return ← list loaded items
  let session ← Script.session doc.path
  let mut exitCode := 0
  for item in items do
    let pkg ← match ← load loaded.config item.path with
      | .ok pkg => pure pkg
      | .error err => return err
    let last := items.getLast?.any (·.path == item.path)
    let result ← one loaded session item pkg name rest last
    if item.workspace.isNone then return result
    if result.exitCode != 0 then
      Script.diagnostic (Display.format result.stderr)
      exitCode := result.exitCode
  return {exitCode}

end Vnpm.RunCommand
