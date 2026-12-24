import Vnpm.Runtime.Diff
import Vnpm.Archive.PackSource
import Vnpm.Runtime.PackOutput
import Vnpm.Runtime.Contents
import Vnpm.CLI.TarLog

namespace Vnpm.Runtime.PackCommand

open CLI Config HttpClient DiffSource Vnpm.Archive.PackPlan

structure Context where
  loaded : Loaded
  cl : Client
  session : Script.Session
  members : List String := []

def Context.cfg (c : Context) := c.loaded.config
def Context.source (c : Context) : Package.Spec.Context := ⟨c.loaded.ctx.cwd, c.loaded.ctx.home⟩

def Context.client (c : Context) (spec : Package.Spec.Result) : Client :=
  {c.cl with cfg := Vnpm.Archive.PackSource.preferences c.cl.cfg spec}

def take {α} (out : Except Result α) : Run α :=
  match out with
  | .ok value => pure value
  | .error e => throw e

def get (c : Context) (spec : Package.Spec.Result) : Run Manifest := do
  DiffSource.manifest (c.client spec) spec

def preflight (c : Context) (args : List String) : Run (List Manifest) := do
  args.mapM fun raw => do
    let m ← get c (← DiffSource.parse c.cfg c.source raw)
    if let .error msg := validate m.pkg then throw (commandError c.cfg "" msg)
    return m

def checkTree (c : Context) (dir : String) : Run Graph.Tree := do
  let opts : Graph.Options := {
    root := dir, home := c.loaded.ctx.home
    extension := {ignore := Graph.Extension.ignored c.cfg}
    extensionHost := some ⟨c.loaded.ctx.nodeExe,c.cfg.string "loglevel" == "silly"⟩}
  match ← loadActual opts with
  | .error e => throw (graphError c.cfg c.session.command dir e)
  | .ok t => return t

def checkOverrides (c : Context) (dir : String) (pkg : Json) : Run Unit := do
  if inspectOverrides pkg then
    let names := offenders (← checkTree c dir)
    if !names.isEmpty then throw (commandError c.cfg "EBUNDLEOVERRIDE" (refusal names))

def flush : Run Unit := do
  Script.diagnostic (← getThe String)
  set ""

def script (c : Context) (dir : String) (pkg : Json) (event : String)
    (extra : Environment := []) : Run Unit := do
  let some cmd := hook (c.cfg.flag "ignore-scripts") pkg event | return
  flush
  let loaded := {c.loaded with config := foreground c.cfg}
  if let some err ← BuildScripts.invoke loaded c.session (Graph.Node.create dir "" pkg) event cmd extra then
    throw err

/-- Root packaging excludes selected workspaces. A selected member
    receives the ignore files of each ancestor through its parent. -/
def inherited (top dir : String) (members : List String) : IO (List String) := do
  if members.isEmpty then return []
  if dir == top then return members.map (Path.relative top)
  if !members.contains dir then return []
  let mut rules := #[]
  let ancestors := (Path.ancestors (Path.parent dir)).reverse
  for parent in ancestors.dropWhile (· != top) do
    for name in [".npmignore",".gitignore"] do
      let file := System.FilePath.mk parent / name
      match ← file.symlinkMetadata.toBaseIO with
      | .error (.noFileOrDirectory ..) => continue
      | .error e => throw e
      | .ok info =>
        if info.type != .file then throw (IO.userError ("Expected regular ignore file: " ++ file.toString))
        rules := rules.push (Utf8.decode (← IO.FS.readBinFile file))
        break
  return rules.toList

def directory (c : Context) (dir : String) (pkg : Json) : Run Vnpm.Archive.Tarball := do
  checkOverrides c dir pkg
  script c dir pkg "prepack"
  let doc ← take (← readDocument c.cfg dir)
  let before ← normalizedPackage dir doc.content
  let policy := Lifecycle.Prepare.policy c.cfg c.source [] [dir]
  if (Lifecycle.Prepare.command policy dir before).isSome then flush
  let loaded := {c.loaded with config := foreground c.cfg}
  let (doc,pkg) ← take (← Prepare.run loaded c.session policy dir doc before ("file:" ++ dir))
  let tree ← checkTree c dir
  let opts : Vnpm.Archive.Packlist.Options := {
    globalIgnore := ← globalIgnore c.cfg
    inherited := ← inherited c.loaded.paths.localPrefix dir c.members}
  let files ← match ← Pack.directory dir doc pkg opts c.source.home (some tree) (some before) with
    | .ok data => pure data
    | .error e =>
      -- The walker's asynchronous files[] errors reach the npm exit
      -- handler without a formatted error or JSON. Keep a typed failure.
      if e == "files is not iterable" || e == "entry.startsWith is not a function" then
        throw {exitCode := 1, stderr := exitLog c.cfg, errorCode := "EINVALIDPACKLIST"}
      throw (commandError c.cfg "" e)
  for (key, msg) in files.warnings do note (warnTar c.cfg key msg)
  let data ← match ← Pack.tarball c.loaded.ctx.nodeExe files.entries with
    | .error e => throw (commandError c.cfg "TAR_BAD_ARCHIVE" e)
    | .ok data => pure data
  let origin := "file:" ++ dir
  let entry ← DiskCache.put c.cl.cachePath ("pacote:tarball:" ++ origin) data
  let some digest := Integrity.parseHash entry.integrity |
    throw (commandError c.cfg "EINTEGRITY" "Invalid stored digest")
  return ⟨.measured data digest,dir,origin,""⟩

def archive (c : Context) (m : Manifest) : Run Vnpm.Archive.Tarball := do
  let cfg := c.cfg
  let cl := c.client m.spec
  let path := m.pkg.text "_resolved"
  if path.isEmpty then throw (commandError cfg "" "Cannot read properties of undefined (reading 'indexOf')")
  let resolved ← DiffSource.parse cfg c.source path
  if !m.spec.registry then allow cfg resolved false
  let expected ← match Vnpm.Archive.PackSource.check m.spec resolved m.pkg with
    | .ok claim => pure claim
    | .error e => throw (commandError cfg e.code e.message)
  -- npm pack forces prefer-online, publish may reuse a previously
  -- measured archive. Never reuse without checking the requested hash.
  if !cl.cfg.flag "prefer-online" then
    if let some sri := expected then
      if let .ok cached ← DiskCache.read cl.cachePath sri then
        return ⟨.checked cached,path,m.spec.format,""⟩
  let tar ← match resolved.source with
    | .path file => checked (← cl.fileTarball file expected)
    | .git _ => do
      let grants ← take (← Review.packing c.loaded)
      let access := Lifecycle.Prepare.policy cfg ⟨c.loaded.paths.localPrefix,c.loaded.ctx.home⟩ grants.entries
      let loaded := {c.loaded with config := foreground cfg}
      checked (← cl.gitTarball resolved ⟨loaded,c.session,access⟩ {globalIgnore := ← globalIgnore cfg}
        (repacked := expected))
    | .remote url =>
      match Registry.Download.remote cfg resolved url with
      | .error err => throw (commandError cfg err.code err.message)
      | .ok target =>
        -- Direct remote URLs do not advertise the locally observed SRI
        -- to the server. Keep enforcing it on the received bytes.
        if m.spec.type == "remote" then checked (← cl.download target expected)
        else checked (← cl.download {target with expected})
    | _ => throw (commandError cfg "ENOTSUP" "unsupported pack source")
  note tar.notice
  return tar

/-- libnpmpack reads the manifest again. The first manifest labels the
    resulting bytes. The second selects hooks and the destination. -/
def build (c : Context) (spec : Package.Spec.Result) (dry : Bool) : Run ByteArray := do
  let m ← get c spec
  let dir := m.pkg.text "_resolved"
  let tar ← if m.file.isSome then directory c dir m.pkg else archive c m
  match output dry m.pkg with
  | .error why => throw (commandError c.cfg "EPACKUNSAFE" why)
  | .ok none => pure ()
  | .ok (some path) =>
    let dest := Path.absolute c.source.base (c.cfg.string "pack-destination" ".")
    take (← PackOutput.write c.cfg dest path tar.payload.data)
  if m.file.isSome then
    script c dir m.pkg "postpack" [("npm_package_from",tar.origin),("npm_package_resolved",tar.resolved),
      ("npm_package_integrity",tar.payload.hash.render)]
  return tar.payload.data

def inspect (cfg : Layers) (node : String) (pkg : Json) (data : ByteArray) : Run Vnpm.Archive.Contents.Report := do
  if (pkg.get "name").string?.isNone then throw (commandError cfg "" "manifest.name.replace is not a function")
  match ← contents pkg data node with
  | .error e => throw (commandError cfg "TAR_BAD_ARCHIVE" e)
  | .ok r => return r

def execute (c : Context) (args : List String) : Run Result := do
  let (args,members) ← match select (Workspaces.requested c.cfg) args with
    | .direct specs warn =>
      if warn then note (logLines c.cfg "warn" "Ignoring workspaces for specified package(s)")
      pure (specs,[])
    | .members extra =>
      let members := (← take (← targets c.loaded)).map Target.path
      pure (members ++ extra,members)
  let c := {c with members}
  let all ← preflight c args
  let reports ← all.mapM fun m => do
    let data ← build c m.spec (c.cfg.flag "dry-run")
    inspect c.cfg c.loaded.ctx.nodeExe m.pkg data
  return TarLog.output c.cfg reports

def run (loaded : Loaded) (args : List String) : IO Result := do
  let cl ← match ← HttpClient.client loaded "pack" with
    | .error err => return commandError loaded.config err.code err.message
    | .ok cl => pure cl.preferOnline
  let c : Context := {loaded,cl,session := ← Script.session "pack"}
  let (r,warnings) ← (execute c args).run.run ""
  let out := match r with | .ok x | .error x => x
  return {out with stderr := warnings ++ out.stderr}

end Vnpm.Runtime.PackCommand
