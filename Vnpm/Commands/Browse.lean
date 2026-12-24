import Vnpm.Lifecycle.Browse
import Vnpm.Commands.Rebuild

namespace Vnpm.BrowseCommand

open CLI Config Vnpm.Runtime Lifecycle.Browse

def explore (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  let some plan := Lifecycle.Browse.explore (cfg.string "shell") args | return usageError cfg doc
  let dir := plan.directory.path (loaded.paths.modules cfg.isGlobal) ++
    (if plan.name.endsWith "/" then "/" else "")
  let pkg ← match ← Script.load cfg dir with
    | .ok pkg => pure pkg
    | .error err =>
      let msg := "It doesn't look like " ++ plan.name ++ " is installed."
      return {err with stderr := ScriptLog.line cfg "error" "explore" msg ++ err.stderr}
  if plan.interactive then Script.standard (banner dir)
  let session ← Script.session doc.path
  let outcome ← Script.invoke loaded session dir pkg "_explore" (.str plan.command)
  match outcome with
  | .ok _ => return {}
  | .error failure =>
    if plan.interactive then
      match failure with
      | .status _ _ _ code => return {exitCode := code}
      | .signal .. => return {exitCode := 1}
      | _ => pure ()
    return failure.result cfg

def edit (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  let [name] := args | return usageError cfg doc
  let some target := Lifecycle.Browse.edit name | return usageError cfg doc
  let dir := target.path (loaded.paths.modules cfg.isGlobal)
  match ← (System.FilePath.mk dir).symlinkMetadata.toBaseIO with
  | .error (.noFileOrDirectory ..) => return PackageError.statMissing cfg dir
  | .error e => return commandError cfg "" e.toString
  | .ok _ => pure ()
  let editor := cfg.string "editor"
  let some invocation := Editor.invocation editor dir | return {exitCode := 1}
  let session ← Script.session doc.path
  let env ← match ← Script.environment loaded session with
    | .error e => return e
    | .ok env => pure env
  let outcome ← loaded.terminal.during <| Posix.run loaded.ctx.cwd invocation.program invocation.args env
  if rebuild outcome then return ← RebuildCommand.run loaded doc [dir]
  match outcome with
  | .exited code => return commandError cfg "" s!"editor process exited with code: {code}"
  | _ => return {exitCode := 1}

end Vnpm.BrowseCommand
