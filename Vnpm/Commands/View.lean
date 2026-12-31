import Vnpm.Runtime.GitSource
import Vnpm.CLI.View
import Vnpm.CLI.Display
import Vnpm.Runtime.Tarball
import Vnpm.Runtime.PackageFacts

namespace Vnpm.ViewCommand

open CLI Config Vnpm.Runtime HttpClient

def directory (cfg : Layers) (path source : String) : IO (Except HttpClient.PackageError Packument) := do
  let raw ← match ← readDocument cfg path with
    | .error e => return .error {result := e}
    | .ok doc => pure doc.content
  let pkg ← match ← normalizeChecked path raw with
    | .ok pkg => pure pkg
    | .error msg => return .error {result := commandError cfg "" msg}
  let tag := cfg.string "tag"
  let version := pkg.text "version" "undefined"
  let tags := Json.obj ((pkg.get? "version").toList.map (tag, ·))
  let dist := Json.obj [("tarball", .str ("file:" ++ path)), ("integrity", .null)]
  let pkg := ((pkg.set "_integrity" .null).set "_resolved" (.str path)).set "_from" (.str source)
  let data := Json.obj [("name", pkg.get "name"), ("dist-tags", tags),
    ("versions", .obj [(version, pkg.set "dist" dist)])]
  return .ok ⟨data, ""⟩

def loadData (cl : Client) (spec : Package.Spec.Result) : IO (Except HttpClient.PackageError Packument) := do
  if let some d := Registry.SourcePolicy.check cl.cfg spec true then
    return .error {result := RegistryError.describe cl.cfg d.code d.summary d.detail}
  match spec.source with
  | .registry _ => cl.preferOnline.packument spec.request
  | .alias target _ => cl.preferOnline.packument target
  | .git g =>
    cl.gitManifest spec true true (observer := {narrow := true, shallow := Package.GitRemote.defaultShallow g})
  | .remote url => cl.preferOnline.remoteManifest spec url true
  | .path path =>
    if path.archive then cl.fileManifest path true
    else directory cl.cfg path.fetch path.save

structure Output where
  stdout : String := ""
  stderr : String := ""
  json : Option Json := none

def render (cfg : Layers) (fields : List String) (data : Registry.View.Data)
    (now : Int) : Except Result Output := do
  let color := cfg.stdoutColor
  let json := cfg.flag "json"
  if fields.isEmpty && !json then
    let mut text := ""
    for (_, m) in data.releases do
      let row ← (CLI.View.pretty data.root m now color (cfg.flag "unicode")).mapError (commandError cfg "")
      text := text ++ row ++ "\n"
    return {stdout := text}
  let rows ← (Registry.View.project data fields json).mapError fun e => commandError cfg e.code e.message
  if json then return {json := Registry.View.jsonResult rows}
  let value := Registry.View.text rows (data.root.text "_id" "undefined") color
  return {stdout := if value.isEmpty then "" else value ++ "\n"}

def one (cl : Client) (ctx : Package.Spec.Context) (arg : String) (fields : List String) :
    IO (Except HttpClient.PackageError Output) := do
  let cfg := cl.cfg
  let spec ← match Package.Spec.parse ctx arg with
    | .ok spec => pure spec
    | .error err => return .error {result := commandError cfg err.code err.message}
  let packet ← match ← loadData cl spec with
    | .ok packet => pure packet
    | .error e => return .error e
  let raw := if ["git", "directory"].contains spec.type then "*" else spec.request.rawSpec
  match Registry.View.prepare packet.data raw (cfg.string "tag") (fields.contains "readme") with
  | .error e =>
    let result := RegistryError.missing cfg e.summary e.id
    return .error {result := {result with stderr := packet.notice ++ result.stderr}, missing := some (e.summary, e.id)}
  | .ok data =>
    let now ← DiskCache.clock
    return ((render cfg fields data now).map fun out => {out with stderr := packet.notice}).mapError
      fun e => {result := {e with stderr := packet.notice ++ e.stderr}}

/-- display.js flushes successful workspaces even on a fatal error. Its
    error fields precede the buffered 404s. Both lists accumulate in reverse. -/
private def flushWorkspace (cfg : Layers) (results missing : Json.Fields) (out : Result) : Result := Id.run do
  if results.isEmpty && missing.isEmpty then return out
  let mut issues := missing.reverse
  if !out.stdout.isEmpty then
    let some (.obj fatal) := (Json.parse out.stdout).toOption.bind (·.get? "error") | return out
    issues := fatal ++ issues
  let mut entries := results
  let mut stderr := out.stderr
  if !issues.isEmpty then
    if (results.lookup "error").any Package.Update.truthy then
      let warning := logLines cfg "warn" "overwriting existing error on json output"
      let trailer := exitLog cfg
      stderr := if stderr.endsWith trailer then
        (stderr.dropSuffix trailer).toString ++ warning ++ trailer
      else stderr ++ warning
    entries := ("error", Json.object issues) :: entries
  return {out with stdout := (Json.object entries.reverse).render "  " ++ "\n", stderr}

def run (loaded : Loaded) (args : List String) : IO Result := do
  let cfg := loaded.config
  let pkg := args.headD "."
  let fields := args.drop 1
  let project := pkg == "." || pkg.startsWith ".@"
  let workspace := Workspaces.requested cfg
  let json := cfg.flag "json"
  let grouped := workspace && project
  let mut errors := ""
  let mut text := ""
  let mut names := [pkg]
  if grouped then
    match ← targets loaded with
    | .error err => return err
    | .ok members => names := members.filterMap (·.workspace)
  else if project then
    if cfg.isGlobal then return commandError cfg "" "Cannot use view command in global mode."
    match ← readDocument cfg loaded.paths.localPrefix false with
    | .error err => return err
    | .ok doc =>
      if !Package.Update.truthy (doc.content.get "name") then
        return commandError cfg "" "Invalid package.json, no \"name\" field"
      names := [Inspect.asString (doc.content.get "name")]
  else if workspace then
    errors := logLines cfg "warn" "Ignoring workspaces for specified package(s)"
  let cl ← match ← client loaded "view" with
    | .error e => return commandError cfg e.code e.message
    | .ok value => pure value
  let ctx : Package.Spec.Context := ⟨loaded.ctx.cwd, loaded.ctx.home⟩
  let mut results := []
  let mut missing := []
  for name in names do
    let arg := if project then name ++ (pkg.drop 1).toString else name
    if !json && grouped && !fields.isEmpty then text := text ++ redact arg ++ ":\n"
    match ← one cl ctx arg fields with
    | .error err =>
      let e := err.result
      if grouped then
        if let some (summary, id) := err.missing then
          let info := Json.obj [("code", .str "E404"), ("summary", .str summary),
            ("detail", .str (RegistryError.missingDetail id))]
          missing := (name, info) :: missing
          if !json then errors := errors ++ (e.stderr.dropSuffix (exitLog cfg)).toString
          continue
      let out := {e with stdout := text ++ e.stdout, stderr := errors ++ e.stderr}
      return if grouped && json then flushWorkspace cfg results missing out else out
    | .ok out =>
      text := text ++ redact out.stdout
      errors := errors ++ out.stderr
      if let some result := out.json then
        let displayed := Display.redactItem result
        if grouped then results := (redact arg, displayed) :: results
        else text := text ++ displayed.render "  " ++ "\n"
  let out : Result := {stdout := text, stderr := errors, exitCode := if missing.isEmpty then 0 else 1}
  return if grouped && json then flushWorkspace cfg results missing out else out

end Vnpm.ViewCommand
