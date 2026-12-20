import Vnpm.Package.GitPlan
import Vnpm.SemVer.Coerce
import Vnpm.CLI.Diagnostics

namespace Vnpm.Runtime.Git

open Package.GitPlan Config CLI

/-- libnpmversion selects Git on PATH. Its options object does not
    propagate npm's configurable git executable to @npmcli/git. -/
def find (ctx : Context) : IO (Option String) := do
  for part in ((ctx.env.lookup "PATH").getD "").splitOn ":" do
    let path := Path.absolute (Path.absolute ctx.cwd part) "git"
    if ← isFile path then return some path
  return none

def missing (cfg : Layers) : Result :=
  let summary := "No git binary found in $PATH"
  let detail := "Failed using git.\nPlease check if you have git installed and in your PATH."
  { stdout := if cfg.flag "json" then jsonError "ENOGIT" summary detail else ""
    stderr := logLines cfg "error" ("code ENOGIT\n" ++ summary ++ "\n\n" ++ detail) ++ exitLog cfg
    exitCode := 1 }

private def failure (cfg : Layers) (cmd : String) (args : List String)
    (output : IO.Process.Output) : Result :=
  let summary := if output.stderr.contains "did not match any file" then
      "The git reference could not be found" else "An unknown git error occurred"
  let command := String.intercalate " " (cmd :: args.map redact)
  let details := [output.stdout, output.stderr].map (redact ·.trimAscii.toString) |>.filter (!·.isEmpty)
  let detail := String.intercalate "\n" (command :: details)
  let code := output.exitCode
  let json := Json.obj [("error", .obj [("code", .num code.toNat), ("summary", .str summary),
                                       ("detail", .str detail)])]
  { stdout := if cfg.flag "json" then json.render "  " ++ "\n" else ""
    stderr := logLines cfg "error" (s!"code {code}\n{summary}\ncommand " ++ detail) ++ exitLog cfg
    exitCode := code }

private def run (cfg : Layers) (dir cmd : String) (args : List String) :
    IO (Except Result String) := do
  let args := "--no-replace-objects" :: args
  let proc ← (IO.Process.output { cmd, args := args.toArray, cwd := some dir }).toBaseIO
  match proc with
  | .error err => return .error (commandError cfg "" err.toString)
  | .ok output =>
    if output.exitCode != 0 then return .error (failure cfg cmd args output)
    return .ok output.stdout.trimAscii.toString

def retrieve (cfg : Layers) (dir : String) (cmd : Option String) : IO (Except Result String) := do
  let some git := cmd | return .error (missing cfg)
  match ← run cfg dir git ["describe", "--tags", "--abbrev=0", "--match=*.*.*"] with
  | .error err => return .error err
  | .ok tag =>
    let some version := SemVer.tagVersion tag |
      return .error (commandError cfg "" ("Tag is not a valid version: " ++ Json.quote tag))
    return .ok version

def prepare (cfg : Layers) (dir : String) (cmd : Option String) (fromTag : Bool) :
    IO (Except Result Permission) := do
  let opts := options cfg
  if !opts.enabled then return .ok disabled
  if !fromTag && !(← (System.FilePath.mk dir / ".git").pathExists) then return .ok disabled
  let state ← match cmd with
    | none => pure State.missing
    | some git =>
      match ← run cfg dir git ["status", "--porcelain=v1", "-uno"] with
      | .error err => return .error err
      | .ok status => pure (if status.isEmpty then State.clean else State.dirty)
  return (check opts state).mapError (commandError cfg "")

def finish (cfg : Layers) (dir : String) (cmd : Option String) (permission : Permission)
    (version : String) (lockUpdated : Bool) : IO (Except Result Unit) := do
  for step in steps permission lockUpdated do
    let some git := cmd | return .error (missing cfg)
    let args := arguments (options cfg) dir version step
    if let .error err ← run cfg dir git args then
      -- libnpmversion permits projects to ignore their lockfiles.
      if step != .addLock then return .error err
  return .ok ()

end Vnpm.Runtime.Git
