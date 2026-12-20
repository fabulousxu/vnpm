import Vnpm.Patch.Selection
import Vnpm.Runtime.Unpack

namespace Vnpm.Runtime.PatchEdit

open Config CLI Patch.Selection System

abbrev Run := ExceptT Result IO

def client (loaded : Loaded) : Run HttpClient.Client := do
  match ← HttpClient.client loaded "patch" with
  | .ok cl => return cl
  | .error e => throw (commandError loaded.config e.code e.message)

def request (cfg : Layers) (r : Release) : Except Result Package.Spec.Request := do
  let req ← (Package.Spec.request (some r.name) r.version).mapError (fun e => commandError cfg e.code e.message)
  unless (SemVer.valid r.version).isSome do
    throw (commandError cfg "EPATCHBADVERSION" ("Invalid patch version: " ++ r.version))
  return req

def manifest (cl : HttpClient.Client) (req : Package.Spec.Request) : Run HttpClient.Packument := do
  match ← cl.manifest req with
  | .ok packet => return packet
  | .error e => throw e.result

/-- Use the same integrity gate and restricted archive decoder as install. -/
def download (cl : HttpClient.Client) (r : Release) : Run (Extract.PackageFiles × String) := do
  let cfg := cl.cfg
  let req ← ExceptT.mk (pure (request cfg r))
  let packet ← manifest cl req
  let tar ← match ← cl.registryTarball req packet.data with
    | .error e => throw (Reify.attach e.result packet.notice)
    | .ok tar => pure tar
  let notice := packet.notice ++ tar.notice
  let claim := Registry.Manifest.integrity (packet.data.get "dist")
  let source ← match Install.Extract.authorize claim tar.payload with
    | .ok source => pure source
    | .error e => throw (Reify.attach (commandError cfg e.code e.message) notice)
  let mask := (cfg.string "umask").toNat?.getD 0
  match ← Extract.decode source mask (← Extract.processMask) true with
  | .ok data => return (data,notice)
  | .error e => throw (Reify.attach (commandError cfg "TAR_BAD_ARCHIVE" ("TAR_BAD_ARCHIVE: " ++ e)) notice)

def protectedDir (ctx : Context) (root path : String) :=
  [ctx.cwd,ctx.home,root,ctx.appRoot].any (fun p => (Path.ancestors p).contains path) ||
    path == "/" || (path.splitOn "/").any (fun part => part.toLower == ".git")

def guardDirectory (loaded : Loaded) (dir : FilePath) : IO Unit := do
  let path := dir.toString
  if !dir.isAbsolute || protectedDir loaded.ctx loaded.paths.localPrefix path then
    throw (IO.userError ("Unsafe patch edit directory: " ++ path))
  let _ ← Transaction.parents "/" (path.drop 1).toString
  match ← Transaction.kind dir with
  | none => return
  | some .dir =>
    if (← Transaction.kind (dir / ".git")).isSome then
      throw (IO.userError ("Refusing to overwrite a Git working directory: " ++ path))
  | _ => throw (IO.userError ("Expected a directory for editing: " ++ path))

def makeDirectory (loaded : Loaded) (r : Release) : IO FilePath := do
  let cfg := loaded.config
  let ctx := loaded.ctx
  let specified := cfg.string "edit-dir"
  if !specified.isEmpty then
    let path := FilePath.mk (Path.absolute ctx.cwd specified)
    guardDirectory loaded path
    IO.FS.createDirAll path
    Transaction.requireRoot path
    return path
  let tmp := (["TMPDIR","TMP","TEMP"].filterMap (ctx.env.lookup ·)).find? (!·.isEmpty)
  let parent := FilePath.mk (Path.absolute ctx.cwd (tmp.getD "/tmp")) / "npm-patch"
  guardDirectory loaded parent
  IO.FS.createDirAll parent
  Transaction.requireRoot parent
  let template := parent / (r.key.replace "/" "+" ++ "-XXXXXX")
  let out ← IO.Process.output {cmd := "/usr/bin/mktemp", args := #["-d","--",template.toString], inheritEnv := false}
  if out.exitCode != 0 then throw (IO.userError out.stderr)
  return FilePath.mk (out.stdout.dropSuffix "\n").toString

/-- An existing directory can be replaced only by explicit request. A
    dependency manifest or .npmrc cannot authorize the removal of user files. -/
def canReplace (cfg : Layers) :=
  (cfg.read .cli "edit-dir").isSome && cfg.read .cli "ignore-existing" == some (.flag true)

def populate (cfg : Layers) (dir : FilePath) (pkg : Extract.PackageFiles) : IO Unit := do
  let existing ← dir.readDir
  if !existing.isEmpty && !canReplace cfg then
    throw (IO.userError "Nonempty edit directory. Use an empty directory or explicitly pass --edit-dir and --ignore-existing.")
  Transaction.withSession dir fun tx => do
    let tmp ← tx.fresh
    Extract.write (dir / tmp) pkg.files
    for e in existing do tx.retire e.fileName
    for e in ← (dir / tmp).readDir do tx.publish (tmp ++ "/" ++ e.fileName) e.fileName

def result (loaded : Loaded) (job : Run Result) : IO Result := do
  try
    match ← job.run with
    | .ok r | .error r => return r
  catch err => return commandError loaded.config "EPATCHUNSAFE" err.toString

end Vnpm.Runtime.PatchEdit
