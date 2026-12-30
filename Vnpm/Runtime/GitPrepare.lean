import Vnpm.Lifecycle.GitPrepare
import Vnpm.Archive.GitTree
import Vnpm.Runtime.Prepare
import Vnpm.Runtime.Pack

namespace Vnpm.Runtime.GitPrepare

open Config CLI System HttpClient Vnpm.Archive.GitTree
open Lifecycle.GitPrepare

structure Context where
  loaded : Loaded
  session : Script.Session
  access : Lifecycle.Prepare.Policy

structure Snapshot where
  doc : Package.Document
  pkg : Json
  blobs : Array Item
  files : Files
  notice : String
  revision : Package.GitSource.Id
  authority : String

/-- The public pacote address can drop ::path: during ref resolution.
    Bind explicit revision requests to the directory used by prepare. -/
def Snapshot.manifest (s : Snapshot) (bindDirectory : Bool) : Json :=
  if bindDirectory then s.pkg.set "_resolved" (.str s.authority) else s.pkg

abbrev Run := ExceptT Result IO

private def failure (cfg : Layers) (program : String) (args : List String) (code : Nat)
    (stdout stderr : ByteArray) : Result :=
  let summary := "git dep preparation failed"
  let command := String.intercalate " " ((program :: args).map redact)
  let output := [stdout, stderr].map fun data => SemVer.trim (Utf8.decode data)
  let lines := output.filter (!·.isEmpty)
  let detail := String.intercalate "\n" (command :: lines)
  let json := Json.obj [("error", .obj [("code", .num code), ("summary", .str summary), ("detail", .str detail)])]
  let log := ScriptLog.line cfg "error"
  {exitCode := code.toUInt32, stdout := if cfg.flag "json" then json.render "  " ++ "\n" else ""
   stderr := ScriptLog.line cfg "error" "code" (toString code) true ++ log "" summary ++ log "command" command ++
     ScriptLog.captured cfg lines ++ exitLog cfg}

/-- Direct exec of our own installation, even if npm on PATH is unrelated. -/
private def install (c : Context) (cfg : Layers) (dir : String) (trail : List String) : Run Unit := do
  let env ← ExceptT.mk (Script.environment c.loaded c.session)
  let exe := CLI.Launcher.executable c.loaded.ctx.appRoot .npm
  let args := options cfg
  let result ← Posix.capture dir exe args (installEnv env trail)
  match result.status with
  | .exited 0 => return
  | .exited n => throw (failure cfg exe args n result.stdout result.stderr)
  | .signaled n => throw (commandError cfg (Lifecycle.Process.signalName n) "git dep preparation failed")
  | .failed errno => throw (commandError cfg "ESPAWN" s!"spawn {exe}: errno {errno}")

def materialize (dir : FilePath) (s : Snapshot) : IO Unit := do
  for b in s.blobs do
    unless contained b.name do throw (IO.userError "Invalid Git preparation path")
    let some data := s.files[b.name]? | throw (IO.userError "Missing Git preparation blob")
    let dest := dir / b.name
    if let some parent := dest.parent then IO.FS.createDirAll parent
    let handle ← IO.FS.Handle.mk dest .writeNew
    handle.write data
    handle.flush
    IO.Prim.setAccessRights dest (if b.mode == 0o755 then 0o755 else 0o644)

private def directory (c : Context) (cl : Client) (root : FilePath)
    (nested : Option (List String)) (opts : Vnpm.Archive.Packlist.Options) : Run Pack.Directory := do
  let dir := root.toString
  let cfg := cl.cfg
  if let some trail := nested then install c cfg dir trail
  unless (← root.symlinkMetadata).type == .dir && (← (root / "package.json").symlinkMetadata).type == .file do
    throw (commandError cfg "EGIT" "Invalid prepared Git package")
  let initial ← ExceptT.mk (readDocument cfg dir)
  let before ← normalizedPackage dir initial.content
  -- This is the same source that was granted preparation by the caller.
  -- Never consult the prepared package for authorization.
  let access := {c.access with entries := [], direct := [dir]}
  let (doc,pkg) ← ExceptT.mk (Prepare.run c.loaded c.session access dir initial before ("file:" ++ dir))
  match ← Pack.directory root doc pkg opts c.loaded.ctx.home none (some before) with
  | .ok data => return data
  | .error msg => throw (commandError cfg "" msg)

private def withSnapshot {ε : Type} (cache : FilePath) (s : Snapshot)
    (read : FilePath → ExceptT ε IO Pack.Directory) : IO (Except ε Pack.Directory) := do
  let _ ← DiskCache.directory cache ["tmp"] true
  let dir := cache / "tmp" / ("git-clone" ++ (← uuid).replace "-" "")
  IO.FS.createDir dir
  try
    IO.Prim.setAccessRights dir 0o700
    materialize dir s
    (read dir).run
  finally
    match ← dir.symlinkMetadata.toBaseIO with
    | .error (.noFileOrDirectory ..) => pure ()
    | .error e => throw e
    | .ok info =>
      if info.type == .dir then IO.FS.removeDirAll dir else IO.FS.removeFile dir

/-- Only committed files. No installation, hook or other project code
    runs when reading the stored bundle, including for ungranted sources. -/
def passive (cache : FilePath) (home : String) (s : Snapshot) (opts : Vnpm.Archive.Packlist.Options) :
    IO (Except String Pack.Directory) := do
  if !(s.pkg.get "bundleDependencies").items.isEmpty then
    return ← withSnapshot cache s fun dir => ExceptT.mk (Pack.directory dir s.doc s.pkg opts home)
  return (Vnpm.Archive.GitTree.prepare s.doc s.pkg s.blobs s.files opts).map fun (entries,warnings) =>
    ⟨entries,warnings⟩

def run (c : Context) (cl : Client) (s : Snapshot) (opts : Vnpm.Archive.Packlist.Options) :
    IO (Except Result Pack.Directory) := do
  let cfg := cl.cfg
  let entries := c.access.entries ++ Lifecycle.AllowScripts.fromConfig cfg [.cli]
  match plan {c.access with entries} s.authority s.pkg (history c.loaded.ctx.env) with
  | .skip =>
    return (← passive cl.cachePath c.loaded.ctx.home s opts).mapError (commandError cfg "")
  | .overflow => return .error (commandError cfg "EGIT" "Git preparation recursion limit exceeded")
  | .directory => withSnapshot cl.cachePath s fun dir => directory c cl dir none opts
  | .install trail => withSnapshot cl.cachePath s fun dir => directory c cl dir (some trail) opts

end Vnpm.Runtime.GitPrepare
