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

def report (packages : List Json) (runtime : Json.Fields) : Json.Fields :=
  let entries := packages.foldl addPackage []
  runtime.foldl (fun acc (key, value) => Json.put key value acc)
    (Json.put "npm" (.str npmVersion) entries)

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
  let out := Json.object (report (packages.push root).toList facts.versions.fields)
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

private def hasScripts (pkg : Json) : Bool :=
  ["preversion", "version", "postversion"].any fun event =>
    Update.truthy ((pkg.get "scripts").get event)

private def changeOne (cfg : Layers) (git : Option String) (requested : String) (item : Target) : IO Result := do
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
  if !cfg.flag "ignore-scripts" && hasScripts file.content then
    return .failure "vnpm: version lifecycle scripts are not implemented"
  let permission ← match ← Git.prepare cfg item.path git tag.isSome with
    | .error err => return err
    | .ok permission => pure permission
  let messages := if permission.warning.isEmpty then ""
    else logLines cfg "warn" ("version " ++ permission.warning)
  let withWarnings := fun (r : Result) => { r with stderr := messages ++ r.stderr }
  let contents := Bump.render file (Bump.manifest file.content change.next)
  if let .error err ← (updateFile file.path file.raw contents).toBaseIO then
    return withWarnings (commandError cfg "" err.toString)
  let lockUpdated ← updateLock item.path change.next
  if let .error err ← Git.finish cfg item.path git permission change.next lockUpdated then
    return withWarnings err
  return withWarnings (.output (cfg.string "tag-version-prefix" ++ change.next))

def change (loaded : Loaded) (requested : String) : IO Result := do
  let cfg := loaded.config
  let items ← if Workspaces.requested cfg then do
      match ← targets loaded with
      | .error err => return err
      | .ok items =>
        if cfg.flag "workspaces-update" then
          return .failure "vnpm: workspace reification after version changes is not implemented"
        pure items
    else pure [{ path := loaded.paths.base cfg.isGlobal : Target }]
  let git ← Git.find loaded.ctx
  let mut messages := ""
  let mut output := ""
  for item in items do
    if let some name := item.workspace then output := output ++ name ++ "\n"
    let result ← changeOne cfg git requested item
    messages := messages ++ result.stderr
    output := output ++ result.stdout
    if result.exitCode != 0 then return { result with stdout := output, stderr := messages }
  return { stdout := output, stderr := messages }

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result :=
  match args with
  | [] => list loaded
  | [requested] => change loaded requested
  | _ => pure (usageError loaded.config doc)

end Vnpm.VersionCommand
