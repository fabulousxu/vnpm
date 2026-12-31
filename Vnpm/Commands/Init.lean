import Vnpm.Runtime.WorkspaceUpdate
import Vnpm.Runtime.ExternalInit
import Vnpm.Package.Init.Workspace
import Vnpm.Package.Init.Create
import Vnpm.Runtime.PackageFacts
import Vnpm.Runtime.Write
import Vnpm.Runtime.InitModule

namespace Vnpm.InitCommand

open CLI Config Package Vnpm.Runtime

def failure (cfg : Layers) (error : Result) : Result :=
  if cfg.flag "json" then error else { error with stdout := "\n" ++ error.stdout }

def write (path : System.FilePath) (existing : Option Document) (pkg : Json) : IO Unit :=
  match existing with
  | some old => do
    if let some content := old.write? pkg then updateFile path old.raw content
  | none => replaceFile path none (pkg.render "  " ++ "\n") none

def baseData (data : Json) : Except String Json :=
  (Normalize.requireContent data).map fun content =>
    match content with
    | .arr _ => .obj (Update.entries content)
    | _ => content

private def template (loaded : Loaded) (host : Option InitModule.Session)
    (visit : InitModule.Visit) (dir : String) : IO Result := do
  let cfg := loaded.config
  let path := System.FilePath.mk dir / "package.json"
  let fail := fun msg => failure cfg (commandError cfg "" msg)
  let interactive := !visit.mode.automatic
  try
    let existing ← match ← path.symlinkMetadata.toBaseIO with
      | .error (.noFileOrDirectory ..) => pure none
      | .error e => throw e
      | .ok _ =>
        match ← readDocument cfg dir with
        | .error err => return failure cfg err
        | .ok doc => pure (some doc)
    let original := (existing.map (·.content)).getD (.obj [])
    let pkg ← match baseData original with
      | .error msg => return fail msg
      | .ok data => pure (Init.initial (← normalizedPackage dir data))
    let custom ← if let some session := host then do
        match ← session.run visit dir pkg with
        | .error .eof => return {exitCode := 1}
        | .error (.error _ "canceled") =>
          return failure cfg {stderr := logLines cfg "warn" "init canceled"}
        | .error (.error code msg) => return failure cfg (commandError cfg code msg)
        | .ok custom => pure custom
      else pure none
    let initial := (custom.map Init.Custom.Output.draft).getD pkg
    let facts ← initFacts dir initial
    let draft ← match custom with
      | some _ => pure initial
      | none =>
        let draft ← match Init.template cfg facts pkg with
          | .error msg => return fail msg
          | .ok draft => pure draft
        if interactive then
          let some completed ← Vnpm.Runtime.Prompt.collect pkg draft | return {exitCode := 1}
          pure completed
        else pure draft
    let main ← match Init.typeEntry draft with
      | .ok main => pure main
      | .error msg => return fail msg
    let hasDts ← (System.FilePath.mk dir / Init.declarations main).pathExists
    let pkg ← match Init.finish facts draft hasDts with
      | .error msg => return fail msg
      | .ok final => pure (custom.map (fun o => Init.Custom.cleanup o.exported final) |>.getD final)
    let preview := match original with
      | .arr _ => original
      | _ => pkg
    let message := s!"{path}:\n\n{preview.render "  "}\n\n\n"
    if interactive then
      Script.standard ("About to write to " ++ message)
      let response ← Vnpm.Runtime.Prompt.ask Init.Prompt.confirm
      match Init.Prompt.save? pkg response with
      | none =>
        if response.isNone then
          if let some session := host then session.interrupt
          return { exitCode := 1 }
        Script.standard "Aborted.\n"
      | some approved => write path existing approved
      return {}
    write path existing pkg
    if custom.any (·.quiet) then return {}
    let output := "Wrote to " ++ message
    if custom.isSome then
      -- A template exit listener may itself write to stdout.
      Script.standard (Display.format output)
      return {}
    return { stdout := output }
  catch e => return fail e.toString

private def initOne (loaded : Loaded) (host : Option InitModule.Session) (dir : String) : IO Result := do
  let cfg := loaded.config
  let visit ← match host with
    | none => pure (⟨Init.Custom.mode (cfg.flag "yes") (cfg.flag "force") false false, ""⟩ : InitModule.Visit)
    | some session =>
      match ← session.prepare with
      | .ok next => pure next
      | .error .eof => return {exitCode := 1}
      | .error (.error code msg) => return failure cfg (commandError cfg code msg)
  if visit.mode.introduce then Script.standard Init.Prompt.introduction
  loaded.terminal.during (template loaded host visit dir)

/-- The next template can print to either stream. Finish the preceding
    workspace's output, including cancellation, before entering it. -/
private def member (loaded : Loaded) (host : Option InitModule.Session) (dir : String) : IO Result := do
  let result ← initOne loaded host dir
  if result.exitCode != 0 then return result
  Script.standard result.stdout
  Script.diagnostic result.stderr
  return {}

private def register (cfg : Layers) (root : String) (original : Json) (dir : String) : IO Result := do
  let members ← match ← workspaceMap root original with
    | .error err => return ← workspaceFailure cfg err
    | .ok members => pure members
  if Init.covered members dir then return {}
  if !(← isFile (Path.absolute dir "package.json")) then return {}
  let doc ← match ← readDocument cfg root with
    | .error err => return err
    | .ok doc => pure doc
  let updated ← match Init.addWorkspace doc.content (Path.relative root dir) with
    | .error err => return commandError cfg err.code err.message
    | .ok updated => pure updated
  if let some next := doc.write? updated then updateFile doc.path doc.raw next
  return {}

private def workspaceRoot (loaded : Loaded) : IO (Except Result Json) := do
  let cfg := loaded.config
  match ← readDocument cfg loaded.paths.localPrefix with
  | .error err =>
    let warn := if err.exitCode == 254 then
        logLines cfg "warn" "init Missing package.json. Try with `--include-workspace-root`."
      else ""
    return .error {err with stderr := warn ++ err.stderr}
  | .ok doc => return .ok doc.content

/-- The policy checked before writing templates may be stale if the root
    template has changed allowScripts. Only a pending update needs a reload. -/
def finishWorkspaces (loaded : Loaded) (doc : CommandDoc) (includeRoot : Bool)
    (members : List String) (prepared : Lifecycle.Implicit.Snapshot) : IO Result := do
  if includeRoot && !members.isEmpty then
    match ← Reify.implicitPolicy loaded with
    | .error err => return err
    | .ok policy => WorkspaceUpdate.run loaded doc members policy
  else
    WorkspaceUpdate.run loaded doc members prepared

private def withTemplates (scope : InitChannel.Scope) (loaded : Loaded) (raw : List String)
    (action : Option InitModule.Session → IO Result) : IO Result := do
  let cfg := loaded.config
  let result ← InitModule.withSession scope loaded raw action
  match result with
  | .ok complete => return complete
  | .error .eof => return {exitCode := 1}
  | .error (.error code msg) => return failure cfg (commandError cfg code msg)

def workspaces (scope : InitChannel.Scope) (loaded : Loaded) (doc : CommandDoc) (raw : List String) : IO Result := do
  let cfg := loaded.config
  let root := loaded.paths.localPrefix
  let filters := (cfg.values "workspace").map Value.render
  let (includeRoot, dirs, reify) ← match Init.workspacePlan cfg root filters with
    | .forbidden => return commandError cfg "EALLOWSCRIPTS" Lifecycle.Policy.projectMessage
    | .needsReify root paths => pure (root, paths, true)
    | .templates root paths => pure (root, paths, false)
  let prepared ← match ← Reify.implicitPolicy loaded reify with
    | .error err => return err
    | .ok policy => pure policy
  withTemplates scope loaded raw fun host => do
    if includeRoot then
      let result ← member loaded host loaded.ctx.cwd
      if result.exitCode != 0 then return result
    let pkg ← match ← workspaceRoot loaded with
      | .error err => return err
      | .ok pkg => pure pkg
    for dir in dirs do
      try
        IO.FS.createDirAll dir
        let result ← member loaded host dir
        if result.exitCode != 0 then return result
        let registered ← register cfg root pkg dir
        if registered.exitCode != 0 then return registered
      catch e => return (commandError cfg "" e.toString)
    let current ← match host with
      | none => pure cfg
      | some session => session.workspaceConfig.get
    unless current.flag "workspaces-update" do return {}
    let refresh := Init.Custom.refreshPolicy reify includeRoot
    finishWorkspaces {loaded with config := current} doc refresh (← WorkspaceUpdate.names dirs) prepared

/-- The initializer may itself create or edit package.json, so invoke it
    before checking registration. Unlike templates, never reify the root. -/
def external (loaded : Loaded) (doc : CommandDoc) (name : String) (rest : List String) : IO Result := do
  let cfg := loaded.config
  let root := loaded.paths.localPrefix
  let s ← ExternalInit.session loaded doc name rest
  match Init.External.scope cfg root with
  | .current => s.invoke loaded.ctx.cwd
  | .members includeRoot dirs =>
    if includeRoot then
      let outcome ← s.invoke loaded.ctx.cwd
      if outcome.exitCode != 0 then return outcome
    let pkg ← match ← workspaceRoot loaded with
      | .error err => return err
      | .ok pkg => pure pkg
    for dir in dirs do
      try
        IO.FS.createDirAll dir
        let outcome ← s.invoke dir
        if outcome.exitCode != 0 then return outcome
        let registered ← register cfg root pkg dir
        if registered.exitCode != 0 then return registered
      catch e => return commandError cfg "" e.toString
    return {}

def run (scope : InitChannel.Scope) (loaded : Loaded) (doc : CommandDoc) (args raw : List String) : IO Result := do
  let cfg := loaded.config
  if let name :: rest := args then return ← external loaded doc name rest
  if Workspaces.requested cfg then return ← workspaces scope loaded doc raw
  withTemplates scope loaded raw fun host => initOne loaded host loaded.ctx.cwd

end Vnpm.InitCommand
