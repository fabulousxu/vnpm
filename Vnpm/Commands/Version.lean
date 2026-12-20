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

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result :=
  match args with
  | [] => list loaded
  | [_] => pure (.failure "vnpm: version changes are not implemented")
  | _ => pure (usageError loaded.config doc)

end Vnpm.VersionCommand
