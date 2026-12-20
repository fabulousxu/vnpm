import Vnpm.Runtime.GitSource
import Vnpm.Runtime.Pack
import Vnpm.Runtime.PackageFacts
import Vnpm.Runtime.Tarball
import Vnpm.Runtime.Trees
import Vnpm.Registry.SourcePolicy
import Vnpm.Diff.Files
import Vnpm.Diff.Plan

namespace Vnpm.Runtime.DiffSource

open CLI Config HttpClient

abbrev Run := ExceptT CLI.Result (StateT String IO)

def note (text : String) : Run Unit := modify (· ++ text)

def checked {α : Type} (input : Except HttpClient.PackageError α) : Run α :=
  match input with
  | .ok x => pure x
  | .error e => throw e.result

def parse (cfg : Layers) (ctx : Package.Spec.Context) (raw : String) : Run Package.Spec.Result :=
  match Package.Spec.parse ctx raw with
  | .error e => throw (commandError cfg e.code e.message)
  | .ok spec => pure spec

def allow (cfg : Layers) (spec : Package.Spec.Result) (root : Bool) : Run Unit := do
  if let some denial := Registry.SourcePolicy.check cfg spec root then
    throw (RegistryError.describe cfg denial.code denial.summary denial.detail)

structure Manifest where
  spec : Package.Spec.Result
  pkg : Json
  file : Option Package.Document := none

def manifest (cl : Client) (spec : Package.Spec.Result) : Run Manifest := do
  allow cl.cfg spec true
  let packet ← match spec.source with
    | .path path =>
      if path.archive then checked (← cl.fileManifest path)
      else
        match ← readDocument cl.cfg path.fetch with
        | .error e => throw e
        | .ok doc =>
          let pkg ← normalizedPackage path.fetch doc.content
          return ⟨spec, pkg.set "_resolved" (.str path.fetch), some doc⟩
    | .remote url => checked (← cl.remoteManifest spec url)
    | .registry _ => checked (← cl.manifest spec.request)
    | .alias target _ => checked (← cl.manifest target)
    | .git _ => checked (← cl.gitManifest spec true)
  note packet.notice
  return ⟨spec, packet.data, none⟩

private def gatherInstalled (root : System.FilePath) (level : Array String) :
    Nat → IO (Array String)
  | 0 => throw (IO.userError "installed package exceeds directory depth")
  | fuel + 1 => do
    let mut names := #[]
    let mut children := #[]
    for relative in level do
      let files := (← (root / relative).readDir).qsort fun a b => a.fileName < b.fileName
      for entry in files do
        if relative.isEmpty && entry.fileName == "node_modules" then continue
        let info ← entry.path.symlinkMetadata
        let name := Graph.Location.join relative entry.fileName
        if info.type == .dir then children := children.push name
        if info.type == .file then names := names.push name
    if !children.isEmpty then return names ++ (← gatherInstalled root children fuel)
    return names

def globalIgnore (cfg : Layers) : IO String := do
  let path := cfg.string "global-ignore-file"
  if path.isEmpty then return ""
  match ← IO.FS.readFile path |>.toBaseIO with
  | .ok s => return s
  | .error (.noFileOrDirectory ..) => return ""
  | .error e => throw e

def directory (cl : Client) (node dir home : String) (doc : Package.Document) (pkg : Json) :
    Run (Array Vnpm.Archive.Entry) := do
  let cfg := cl.cfg
  let root := System.FilePath.mk dir
  if !cfg.flag "ignore-scripts" && !((pkg.get "scripts").text "prepare").isEmpty then
    throw (commandError cfg "ENOTSUP" "vnpm does not yet run directory prepare scripts")
  if let .error e ← Extension.check dir {} then throw (commandError cfg e.code e.message)
  let result ← Pack.directory root doc pkg {globalIgnore := ← globalIgnore cfg} home
  let data ← match result with
    | .error err => throw (commandError cfg "" err)
    | .ok data => pure data
  for (key, msg) in data.warnings do note (warnTar cfg key msg)
  match ← Pack.tarball node data.entries with
  | .error e => throw (commandError cfg "TAR_BAD_ARCHIVE" e)
  | .ok bytes =>
    let _ ← DiskCache.put cl.cachePath ("pacote:tarball:file:" ++ dir) bytes
    return data.entries

def read (cl : Client) (ctx : Package.Spec.Context) (top node : String) (m : Manifest) :
    Run (Array Vnpm.Archive.Entry) := do
  let cfg := cl.cfg
  let path := m.pkg.text "_resolved"
  if path.isEmpty then throw (commandError cfg "" "Invalid package manifest: no `dist.tarball` field")
  let resolved ← parse cfg ctx path
  if let some doc := m.file then
    if Diff.installedPath top path then
      let root := System.FilePath.mk path
      match ← Pack.collect root m.pkg (← gatherInstalled root #[""] 512).toList with
      | .error err => throw (commandError cfg "" err)
      | .ok data => return data
    allow cfg resolved false
    return ← directory cl node path ctx.home doc m.pkg
  if !m.spec.registry then allow cfg resolved false
  if m.spec.registry && resolved.type != "remote" then
    throw (commandError cfg "ERR_INVALID_URL" "Invalid URL")
  let tar ← match resolved.source with
    | .path file => checked (← cl.fileTarball file)
    | .git _ => checked (← cl.gitTarball resolved node {globalIgnore := ← globalIgnore cfg})
    | .remote url =>
      let digest ← if m.spec.registry then
          match Registry.Download.registry cfg m.spec.request m.pkg with
          | .error err => throw (commandError cfg err.code err.message)
          | .ok target => pure target.expected
        else pure none
      match Registry.Download.remote cfg resolved url with
      | .error err => throw (commandError cfg err.code err.message)
      | .ok target => checked (← cl.download target digest)
    | _ => throw (commandError cfg "ENOTSUP" "unsupported diff tarball source")
  note tar.notice
  match ← Archive.read tar.payload.data with
  | .error err => throw (commandError cfg "TAR_BAD_ARCHIVE" err)
  | .ok entries => return entries

end Vnpm.Runtime.DiffSource
