import Vnpm.Runtime.WorkspaceUpdate
import Vnpm.Runtime.Script
import Vnpm.Lifecycle.Version
import Vnpm.Runtime.Git
import Vnpm.Package.Bump
import Vnpm.Runtime.Write
import Vnpm.Runtime.PackageFile
import Vnpm.Runtime.Node
import Vnpm.Package.Update
import Vnpm.Data.Inspect

namespace Vnpm.VersionCommand

open Config CLI Vnpm.Runtime

def addPackage (acc : Json.Fields) (pkg : Json) : Json.Fields :=
  let name := pkg.get "name"
  let version := pkg.get "version"
  let key := Inspect.asString name
  if Package.Update.truthy name && Package.Update.truthy version && key != "__proto__" then
    Json.put key version acc
  else acc

def report (packages : List Json) (runtime : Json.Fields) (installed := npmVersion) : Json.Fields :=
  let entries := packages.foldl addPackage []
  runtime.foldl (fun acc (key, value) => Json.put key value acc)
    (Json.put "npm" (.str installed) entries)

/-- The command reads its root with JSON.parse, even when the workspace root is
    not itself selected. Unreadable or malformed root manifests are ignored. -/
private def manifest (cfg : Layers) (dir : String) (strict : Bool) : IO (Except Result Json) := do
  let path := Path.absolute dir "package.json"
  let fallback := fun msg => if strict then .error (commandError cfg "" msg) else .ok (.obj [])
  unless ← isFile path do return fallback s!"not a file: {path}"
  let .ok raw ← (IO.FS.readFile path).toBaseIO | return fallback s!"Cannot read {path}"
  match Json.parse raw with
  | .error why => return fallback why
  | .ok .null => return .error (commandError cfg "" "Cannot read properties of null (reading 'name')")
  | .ok data => return .ok data

def list (loaded : Loaded) : IO Result := do
  let cfg := loaded.config
  let mut packages := #[]
  if Workspaces.requested cfg then
    let items ← match ← targets loaded with
      | .error err => return err
      | .ok items => pure items
    for item in items do
      match ← manifest cfg item.path true with
      | .error err => return err
      | .ok pkg => packages := packages.push pkg
  let root ← match ← manifest cfg (loaded.paths.base cfg.isGlobal) false with
    | .error err => return err
    | .ok pkg => pure pkg
  let facts ← match ← nodeInfo loaded.ctx with
    | .error err => return commandError cfg "" err
    | .ok facts => pure facts
  let out := Json.object (report (packages.push root).toList facts.versions.fields cfg.toolVersion)
  if cfg.flag "json" then return .output (out.render "  ")
  return .output (Inspect.value (some out) (cfg.string "color" == "always") 2)

open Package

/-- Like libnpmversion, a missing or malformed lock is not an error. If a
    readable file changes concurrently the stale-data guard prevents the write. -/
private def updateLock (dir next : String) : IO Bool := do
  let path := Path.absolute dir "package-lock.json"
  unless ← isFile path do return false
  let .ok raw ← (IO.FS.readFile path).toBaseIO | return false
  let .ok file := decode path raw | return false
  if file.content == .null then return false
  let contents := Bump.render file (Bump.lockfile file.content next)
  return (← (updateFile path raw contents).toBaseIO).isOk

private def changeOne (loaded : Loaded) (session : Script.Session) (git : Option String)
    (requested : String) (item : Target) : IO Result := do
  let cfg := loaded.config
  let file ← match ← readDocument cfg item.path false with
    | .error err => return err
    | .ok file => pure file
  let current ← match Bump.currentVersion file.content with
    | .error err => return commandError cfg "" err
    | .ok current => pure current
  let tag ← if requested == "from-git" then do
      match ← Git.retrieve cfg item.path git with
      | .error err => return err
      | .ok version => pure (some version)
    else pure none
  let change ← match Bump.choose current requested (cfg.string "preid") (cfg.flag "allow-same-version") tag with
    | .error err => return commandError cfg "" err
    | .ok change => pure change
  let permission ← match ← Git.prepare cfg item.path git tag.isSome with
    | .error err => return err
    | .ok permission => pure permission
  if !permission.warning.isEmpty then
    Script.diagnostic (logLines cfg "warn" ("version " ++ permission.warning))
  let steps := Lifecycle.versionSteps file.content change.next (cfg.flag "ignore-scripts")
  let mut lockUpdated := false
  for step in steps do
    match step with
    | .event name pkg cmd =>
      let result ← Script.run loaded session item.path pkg name cmd [] (Lifecycle.versionEnv change)
      if let .error err := result then return err
    | .save updated =>
      let contents := Bump.render file updated
      if let .error err ← (updateFile file.path file.raw contents).toBaseIO then
        return commandError cfg "" err.toString
      lockUpdated ← updateLock item.path change.next
    | .git =>
      if let .error err ← Git.finish cfg item.path git permission change.next lockUpdated then
        return err
  return .output (cfg.string "tag-version-prefix" ++ change.next)

def change (loaded : Loaded) (doc : CommandDoc) (requested : String) : IO Result := do
  let cfg := loaded.config
  let items ← if Workspaces.requested cfg then do
      match ← targets loaded with
      | .error err => return err
      | .ok items => pure items
    else pure [{ path := loaded.paths.base cfg.isGlobal : Target }]
  let members := items.filterMap (·.workspace)
  if Install.WorkspaceUpdate.forbidden cfg members then
    return commandError cfg "EALLOWSCRIPTS" Lifecycle.Policy.projectMessage
  let policy ← match ← Reify.implicitPolicy loaded (cfg.flag "workspaces-update" && !members.isEmpty) with
    | .error err => return err
    | .ok policy => pure policy
  let git ← Git.find loaded.ctx
  let session ← Script.session "version"
  for item in items do
    if let some name := item.workspace then Script.standard (name ++ "\n")
    let result ← changeOne loaded session git requested item
    if result.exitCode != 0 then return result
    Script.standard result.stdout
  WorkspaceUpdate.run loaded doc members policy

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result :=
  match args with
  | [] => list loaded
  | [requested] => change loaded doc requested
  | _ => pure (usageError loaded.config doc)

end Vnpm.VersionCommand
