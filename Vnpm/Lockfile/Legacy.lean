import Vnpm.Lockfile.Load
import Vnpm.Lockfile.Spec

namespace Vnpm.Lockfile

open Package Package.Update Graph

def pkgMetaKeys := ["version", "dependencies", "peerDependencies", "peerDependenciesMeta",
  "optionalDependencies", "bundleDependencies", "acceptDependencies", "funding", "engines",
  "os", "cpu", "libc", "_integrity", "license", "hasInstallScript", "bin", "deprecated", "workspaces"]

def metaValue (pkg : Json) (key : String) : Option Json := do
  let value ← pkg.get? key
  guard (truthy value)
  if key == "license" && truthy (value.get "type") then return value.get "type"
  match value with
  | .obj [] | .arr [] => none
  | _ => some value

def copyMeta (pkg data : Json) : Json :=
  pkgMetaKeys.foldl (fun out key =>
    match metaValue pkg key with
    | none => out
    | some value => out.set (key.dropPrefix "_").toString value) data

namespace Legacy

def metadata (ctx : Spec.Context) (loc : String) (name : Option String) (lock : Json)
    (spec : Option Spec.Result) : Json := Id.run do
  let mut record := Json.obj []
  match lock.get "requires" with
  | .obj _ | .arr _ => record := record.set "requires" (lock.get "requires")
  | _ => pure ()
  if truthy (lock.get "optional") then record := record.set "optional" (.bool true)
  if truthy (lock.get "dev") then record := record.set "dev" (.bool true)
  if loc.isEmpty then record := record.assign "name" (lock.get? "name")
  if truthy (lock.get "integrity") then record := record.set "integrity" (lock.get "integrity")
  if let some req := spec then
    if truthy (lock.get "version") && !truthy (lock.get "integrity") then
      if let .git git := req.source then return record.set "resolved" (.str (gitUrl git))
      if req.registry then record := record.set "version" (lock.get "version")
    if truthy (lock.get "resolved") || !req.registry then
      match req.source with
      | .registry _ | .alias .. => record := record.set "resolved" (lock.get "resolved")
      | .path path => record := record.set "resolved" (.str ("file:" ++ relative ctx.base path.fetch))
      | _ =>
        if let some url := req.fetch? then record := record.set "resolved" (.str url)
    if !truthy (record.get "version") then
      match req.source with
      | .remote _ | .path _ =>
        let dep := name.getD ""
        if let some (realName, version) := fromTgz dep (req.fetch?.getD "") then
          record := record.set "version" (.str version)
          if realName != dep then record := record.set "name" (.str realName)
      | .alias target _ =>
        record := record.assign "name" (target.name.map Json.str)
        record := record.set "version" (.str (SemVer.trim target.rawSpec))
      | .registry (.version _) => record := record.set "version" (.str (req.fetch?.getD ""))
      | _ => pure ()
  if truthy (lock.get "bundled") then record := record.set "inBundle" (.bool true)
  return record

structure Index where
  locations : List String := []
  values : Std.HashMap String Json := {}

def Index.put (index : Index) (loc : String) (record : Json) : Index :=
  { locations := if index.values.contains loc then index.locations else loc :: index.locations
    values := index.values.insert loc record }

def Index.lookup (index : Index) (loc : String) : Option Json := index.values[loc]?

def target? (ctx : Spec.Context) (spec : Option Spec.Result) : Option String := do
  let some req := spec | none
  let .path path := req.source | none
  guard (!path.archive)
  return relative ctx.base path.fetch

/-- A v1 dependency's exact registry version identifies its package even
    when the selected download URL has no package name in its basename.
    Do not infer a pin from a range, a tag, or a local source. -/
def pin? (ctx : Spec.Context) (slot : String) (lock info : Json) :
    Option (Spec.Request × SemVer.Version) := do
  let url := info.text "resolved"
  guard (!truthy (info.get "link") && (url.isEmpty || url.startsWith "https://" || url.startsWith "http://"))
  let spec ← (Spec.resolve ctx slot (lock.text "version")).toOption
  let (req,.version v) ← spec.registryTarget? | none
  return (req,v)

/-- Install and ci need the archive identity when converting a purely
    legacy lock. Keep the unmodified shrinkwrap projection for readers. -/
def forInstall (ctx : Spec.Context) (name : Option String) (lock info : Json) : Json := Id.run do
  let some slot := name | return info
  let some (target,version) := pin? ctx slot lock info | return info
  let some pkg := target.name | return info
  return (info.set "name" (.str pkg)).set "version" (.str version.full)

def expand (ctx : Spec.Context) (loc : String) (name : Option String) (lock : Json)
    (index : Index) (fuel : Nat) (install := false) : Except Error Index :=
  match fuel with
  | 0 => .error ⟨"", "legacy dependency depth exceeds parser limit"⟩
  | n + 1 => do
    let spec := spec? ctx name lock
    let mut out := index
    let mut parent := loc
    match target? ctx spec with
    | some target =>
      out := out.put loc (.obj [("link", .bool true), ("resolved", .str target)])
      parent := target
      unless out.values.contains target do
        let targetLock := lock.set "version" .null
        let parsed := spec? ctx name targetLock
        if (target? ctx parsed).isSome then throw ⟨"", "recursive legacy directory reference"⟩
        out := out.put target (metadata ctx target name targetLock parsed)
    | none =>
      let info := metadata ctx loc name lock spec
      out := out.put loc (if install then forInstall ctx name lock info else info)
    for (dep, child) in entries (lock.get "dependencies") do
      if !truthy child then continue
      out ← expand ctx (Location.dependency parent dep) (some dep) child out n install
    return out

def depKey (fromPkg : Json) (target : Option Json) : String :=
  let dep := target.getD .null
  if truthy (dep.get "optional") && !truthy (fromPkg.get "optional") then "optionalDependencies"
  else if truthy (dep.get "dev") && !truthy (fromPkg.get "dev") then "devDependencies"
  else "dependencies"

def resolve (index : Index) (loc name : String) : Option (String × Json) :=
  Location.resolve? index.lookup (Location.directories loc) name

def fix (index : Index) (root : Json) (loc : String) (data : Json) : Json := Id.run do
  if loc.isEmpty then return copyMeta root data
  if !truthy (data.get "requires") then return data
  let mut out := data
  for (name, value) in entries (data.get "requires") do
    let key := depKey data ((resolve index loc name).map Prod.snd)
    out := out.set key ((out.get key).set name value)
  return out.erase "requires"

def convert (ctx : Spec.Context) (pkg : Json) (state : State) (install := false) : Except Error State := do
  if !state.needsLegacy then return state
  let index ← expand ctx "" none state.data {} 1025 install
  let packages := Json.obj (index.locations.reverse.filterMap fun loc => do
    return (loc, fix index pkg loc (← index.lookup loc)))
  return { state with data := state.data.set "packages" packages, needsLegacy := false }

end Legacy
end Vnpm.Lockfile
