import Vnpm.Runtime.GitSource
import Vnpm.Runtime.Prepare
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

def manifest (cl : Client) (spec : Package.Spec.Result) (full := false)
    (git : GitSource.Observer := {}) : Run Manifest := do
  allow cl.cfg spec true
  let packet ← match spec.source with
    | .path path =>
      if path.archive then checked (← cl.fileManifest path)
      else
        match ← readDocument cl.cfg path.fetch with
        | .error e => throw e
        | .ok doc =>
          let pkg ← match ← normalizeChecked path.fetch doc.content with
            | .ok pkg => pure pkg
            | .error msg => throw (commandError cl.cfg "" msg)
          return ⟨spec, pkg.set "_resolved" (.str path.fetch), some doc⟩
    | .remote url => checked (← cl.remoteManifest spec url)
    | .registry _ => checked (← cl.manifest spec.request full)
    | .alias target _ => checked (← cl.manifest target full)
    | .git _ => checked (← cl.gitManifest spec true (observer := git))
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

abbrev Scripts := GitPrepare.Context

def directory (cl : Client) (scripts : Scripts) (dir home : String) (doc : Package.Document) (pkg : Json) :
    Run (Array Vnpm.Archive.Entry) := do
  let cfg := cl.cfg
  let root := System.FilePath.mk dir
  if let .error e ← Extension.check dir {} then throw (commandError cfg e.code e.message)
  -- Spec selection may fall back after an inventory failure. Packing a
  -- directory still needs its own successful scan after prepare, even
  -- without bundled dependencies. Do not run extensions from that source.
  let tree ← match ← loadActual {root := dir, home} with
    | .error e => throw (graphError cfg "diff" dir e)
    | .ok tree => pure tree
  let result ← Pack.directory root doc pkg {globalIgnore := ← globalIgnore cfg} home (some tree)
  let data ← match result with
    | .error err => throw (commandError cfg "" err)
    | .ok data => pure data
  for (key, msg) in data.warnings do note (warnTar cfg key msg)
  match ← Pack.tarball scripts.loaded.ctx.nodeExe data.entries with
  | .error e => throw (commandError cfg "TAR_BAD_ARCHIVE" e)
  | .ok bytes =>
    let _ ← DiskCache.put cl.cachePath ("pacote:tarball:file:" ++ dir) bytes
    return data.entries

def read (cl : Client) (ctx : Package.Spec.Context) (top : String) (scripts : Scripts) (m : Manifest) :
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
    return ← directory cl scripts path ctx.home doc m.pkg
  if !m.spec.registry then allow cfg resolved false
  if m.spec.registry && resolved.type != "remote" then
    throw (commandError cfg "ERR_INVALID_URL" "Invalid URL")
  let tar ← match resolved.source with
    | .path file => checked (← cl.fileTarball file)
    | .git _ => checked (← cl.gitTarball resolved scripts {globalIgnore := ← globalIgnore cfg})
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

def sourceDir (top : String) (m : Manifest) : Option String := do
  guard m.file.isSome
  let path := m.pkg.text "_resolved"
  guard (!path.isEmpty && !Diff.installedPath top path)
  return path

def prepare (scripts : Scripts) (top : String) (m : Manifest) : IO (Except Result Manifest) := do
  let some path := sourceDir top m | return .ok m
  let some doc := m.file | return .ok m
  match ← Prepare.run scripts.loaded scripts.session scripts.access path doc m.pkg ("file:" ++ path) with
  | .error err => return .error err
  | .ok (fresh,pkg) => return .ok {m with file := some fresh, pkg := pkg.set "_resolved" (.str path)}

/-- libnpmdiff fetches the two tarballs concurrently. Run distinct
    background hooks together, then pack the fresh documents. Never
    change the versions used to label the diff or run installed hooks. -/
def pair (cl : Client) (ctx : Package.Spec.Context) (top : String) (scripts : Scripts)
    (left right : Manifest) : Run (Array Vnpm.Archive.Entry × Array Vnpm.Archive.Entry) := do
  let cfg := cl.cfg
  for m in [left,right] do
    if let some path := sourceDir top m then allow cfg (← parse cfg ctx path) false
  let hook := fun (m : Manifest) => (sourceDir top m).bind fun path =>
    Lifecycle.Prepare.command scripts.access path m.pkg
  let (first,second) ← if !cfg.foregroundPackageScripts && (hook left).isSome && (hook right).isSome &&
      sourceDir top left != sourceDir top right then do
      if let .error e ← Script.environment scripts.loaded scripts.session then throw e
      let job ← IO.asTask (prio := .dedicated) (prepare scripts top left)
      let b ← (prepare scripts top right).toBaseIO
      let a ← IO.ofExcept job.get
      pure (a,← IO.ofExcept b)
    else do
      let a ← prepare scripts top left
      if let .error e := a then
        if !cfg.foregroundPackageScripts || e.errorCode != "SIGPIPE" || (hook right).isSome then throw e
      pure (a,← prepare scripts top right)
  let fetch := read cl ctx top scripts
  match first,second with
  | .ok a,.ok b =>
    -- libnpmdiff starts both tarballs. An already prepared directory
    -- completes its cache write while the Git install is still running.
    if let .git _ := a.spec.source then
      if (sourceDir top b).isSome && !scripts.access.ignore && Lifecycle.GitPrepare.required a.pkg then
        let right ← fetch b
        return (← fetch a, right)
    return (← fetch a,← fetch b)
  | .error e,.ok m | .ok m,.error e =>
    -- Node ignores SIGPIPE, so run-script keeps the process alive for
    -- the signal grace period. A ready local peer finishes its cache write.
    if cfg.foregroundPackageScripts && e.errorCode == "SIGPIPE" && (sourceDir top m).isSome then
      let _ ← fetch m
    throw e
  | .error e,.error _ => throw e

end Vnpm.Runtime.DiffSource
