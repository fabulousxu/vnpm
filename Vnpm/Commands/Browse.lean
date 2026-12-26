import Vnpm.Lifecycle.Browse
import Vnpm.Commands.Rebuild

namespace Vnpm.BrowseCommand

open CLI Config Vnpm.Runtime Lifecycle.Browse

def exploreLoadError (cfg : Layers) (name : String) (err : Result) : Result :=
  let msg := "It doesn't look like " ++ name ++ " is installed."
  {err with stderr := ScriptLog.line cfg "error" "explore" msg ++ err.stderr}

/-- Only an interactive child exit hides the diagnostic. A rejected launch
    still reports its original error and cannot indicate success to the host. -/
def exploreFailure (cfg : Layers) (interactive : Bool) (err : Script.Failure) : Result :=
  let result : Result := match interactive, err with
    | true, .status _ _ _ code => {exitCode := code}
    | true, .signal .. => {exitCode := 1}
    | _, failure => failure.result cfg
  {result with exitCode := if result.exitCode == 0 then 1 else result.exitCode}

theorem exploreFailure_nonzero (cfg : Layers) (interactive : Bool) (err : Script.Failure) :
    (exploreFailure cfg interactive err).exitCode ≠ 0 := by
  have nonzero (code : UInt32) : (if code == 0 then (1 : UInt32) else code) ≠ 0 := by
    by_cases h : code = 0 <;> simp [h]
  exact nonzero _

def explore (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  let some plan := Lifecycle.Browse.explore (cfg.string "shell") args | return usageError cfg doc
  let dir := plan.directory.path (loaded.paths.modules cfg.isGlobal) ++
    (if plan.name.endsWith "/" then "/" else "")
  let pkg ← match ← Script.load cfg dir with
    | .ok pkg => pure pkg
    | .error err => return exploreLoadError cfg plan.name err
  if plan.interactive then Script.standard (banner dir)
  let session ← Script.session doc.path
  let outcome ← Script.invoke loaded session dir pkg "_explore" (.str plan.command)
  match outcome with
  | .ok _ => return {}
  | .error failure => return exploreFailure cfg plan.interactive failure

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
