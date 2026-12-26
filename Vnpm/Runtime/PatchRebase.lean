import Vnpm.Patch.Rebase
import Vnpm.Runtime.PatchFiles
import Vnpm.Runtime.PatchApply
import Vnpm.CLI.Trace

namespace Vnpm.Runtime.PatchRebase

open CLI Config Patch.Rebase Install.Extract System

/-- The throwaway repository has no remote or user config, hooks, global
    attributes, credential helpers or project-controlled Git executable. -/
private def git (repo : FilePath) (args : Array String) : IO IO.Process.Output := do
  let opts := #["--no-pager","--no-replace-objects",
    "-c","gc.auto=0","-c","maintenance.auto=false","-c","commit.gpgsign=false",
    "-c","user.name=npm","-c","user.email=npm@npmjs.com","-c","init.templateDir=",
    "-c","core.fsmonitor=false","-c","core.hooksPath=/dev/null","-c","protocol.allow=never",
    "-c","core.attributesFile=/dev/null","-c","core.excludesFile=/dev/null"]
  IO.Process.output {
    cmd := "/usr/bin/git", args := opts ++ args, cwd := some repo, inheritEnv := false,
    env := #[("GIT_CONFIG_NOSYSTEM",some "1"),("GIT_CONFIG_GLOBAL",some "/dev/null"),
      ("GIT_TERMINAL_PROMPT",some "0"),("GIT_ALLOW_PROTOCOL",some ""),("GIT_NO_LAZY_FETCH",some "1"),
      ("GIT_MERGE_AUTOEDIT",some "no"),("LC_ALL",some "C")] }

private def check (repo : FilePath) (args : Array String) : IO String := do
  let out ← git repo args
  if out.exitCode != 0 then throw (IO.userError out.stderr)
  return out.stdout

private def checkpoint (repo : FilePath) (name : String) : IO Unit := do
  let _ ← check repo #["add","-Af"]
  let _ ← check repo #["commit","-qm",name,"--allow-empty"]

private def names (repo : FilePath) (rel : String) (out : Array String) : Nat → IO (Array String)
  | 0 => throw (IO.userError "Merge directory too deep")
  | depth+1 => do
    let mut paths := out
    for entry in ← (repo / rel).readDir do
      if entry.fileName.toLower == ".git" then continue
      let path := Graph.Location.join rel entry.fileName
      match (← entry.path.symlinkMetadata).type with
      | .dir => paths ← names repo path paths depth
      | .file => paths := paths.push path
      | _ => throw (IO.userError ("Unsafe merge output: " ++ path))
    return paths

private def member (name : String) (bytes : ByteArray) (mode : Nat) : IO Member := do
  let parts := name.splitOn "/"
  if h : Archive.safePath parts then return ⟨⟨parts,h⟩,bytes,mode⟩
  throw (IO.userError ("Invalid merge path: " ++ name))

private def conflict (repo : FilePath) (marker : Json) : IO (Array Member) := do
  let paths ← names repo "" #[] 512
  let modes ← Pack.modes repo paths.toList
  let mut out := #[]
  let mut size := 0
  for name in paths, mode in modes do
    if name == Patch.Create.marker then continue
    let file := repo / name
    size := size + (← file.symlinkMetadata).byteSize.toNat
    if size > Runtime.Archive.limit then throw (IO.userError "Patch conflict too large")
    out := out.push (← member name (← IO.FS.readBinFile file) mode)
  let permissions := 0o666 &&& (0o777 ^^^ ((← Extract.processMask) % 512))
  return out.push (← member Patch.Create.marker (marker.render "" ++ "\n").toUTF8 permissions)

private def merge (work : FilePath) (base next : Extract.PackageFiles) (patch : ByteArray)
    (marker : Json) : IO Outcome := do
  let repo := work / "repo"
  Extract.write repo base.files
  let _ ← check repo #["init","-q","-b","base"]
  checkpoint repo "base"
  let _ ← check repo #["checkout","-q","-b","theirs"]
  if let .error e ← (PatchApply.applyTo repo patch).run then return .stale e.message
  checkpoint repo "theirs"
  let _ ← check repo #["checkout","-q","-b","ours","base"]
  let _ ← check repo #["rm","-rqf","."]
  let fresh := work / "new"
  Extract.write fresh next.files
  for item in ← fresh.readDir do IO.FS.rename item.path (repo / item.fileName)
  checkpoint repo "ours"
  let result ← git repo #["merge","--no-edit","theirs"]
  if result.exitCode != 0 then
    let unmerged ← check repo #["ls-files","--unmerged"]
    if unmerged.trimAscii.isEmpty then throw (IO.userError result.stderr)
    return .conflict (← conflict repo marker)
  let after ← PatchFiles.read repo
  let .ok out := Patch.Create.generate (PatchFiles.original next) after |
    throw (IO.userError "Rebased patch did not replay")
  return .merged out.diff

private def retryable : IO.Error → Bool
  | .unsatisfiedConstraints .. | .resourceBusy .. | .permissionDenied _ 1 _ => true
  | .resourceExhausted _ n _ => n == 23 || n == 24
  | _ => false

/-- The temporary Git index may still be in use. Match the ten linear
    retries requested by patch.js for a recursive work-directory removal. -/
private def removeWork (dir : FilePath) : IO Unit := do
  for attempt in [:11] do
    match ← (IO.FS.removeDirAll dir).toBaseIO with
    | .ok () | .error (.noFileOrDirectory ..) => return
    | .error err =>
      if attempt == 10 || !retryable err then throw err
      IO.sleep ((attempt + 1) * 100).toUInt32

def cleanup (cfg : Layers) (dir : FilePath) (remove : FilePath → IO Unit) : BaseIO Unit := do
  if let .error err ← (remove dir).toBaseIO then
    let message := redact s!"could not remove {dir}: {err}"
    let line := Trace.terminal cfg (Trace.event .verbose "patch" message)
    discard <| (Script.diagnostic line).toBaseIO

/-- Cleanup runs after either outcome and cannot replace the merge result,
    a stale patch diagnosis or an exception from Git. -/
def preserve {α : Type} (action : IO α) (after : BaseIO Unit) : IO α := do
  let result ← action.toBaseIO
  after
  EIO.ofExcept result

def runWithCleanup (cfg : Layers) (base next : Extract.PackageFiles) (patch : ByteArray) (marker : Json)
    (remove : FilePath → IO Unit) :
    IO (Except Result Outcome) := do
  unless importable base.files next.files do
    return .error (commandError cfg "EPATCHUNSAFE" "Package contains Git metadata")
  try
    let dir ← IO.FS.createTempDir
    return .ok (← preserve (merge dir base next patch marker) (cleanup cfg dir remove))
  catch err => return .error (commandError cfg "EGIT" (redact err.toString))

def run (cfg : Layers) (base next : Extract.PackageFiles) (patch : ByteArray) (marker : Json) :
    IO (Except Result Outcome) :=
  runWithCleanup cfg base next patch marker removeWork

end Vnpm.Runtime.PatchRebase
