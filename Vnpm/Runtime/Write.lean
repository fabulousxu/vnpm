import Vnpm.Runtime.Files

namespace Vnpm.Runtime

namespace WriteGuard

open System

structure Snapshot where
  target : FilePath
  content : Option String

/-- If a staging file has already been prepared, also require the same
    canonical destination. Missing and empty are distinct states. -/
def select (expected : Option String) (prior : Option FilePath) (current : Snapshot) : Option FilePath :=
  if current.content == expected && prior.all (· == current.target) then some current.target
  else none

inductive Missing
  | keep | resolve | create

private def observe (path : FilePath) (missing : Missing) : IO Snapshot := do
  if path.toString.contains '\x00' then throw (IO.userError "Invalid file path")
  match ← path.symlinkMetadata.toBaseIO with
  | .ok info =>
    unless info.type == .file || (info.type == .symlink && (← isFile path.toString)) do
      throw (IO.userError s!"Not a regular file: {path}")
    let dest ← IO.FS.realPath path
    return ⟨dest, some (← IO.FS.readFile dest)⟩
  | .error (.noFileOrDirectory ..) =>
    if let .keep := missing then return ⟨path, none⟩
    let some name := path.fileName | throw (IO.userError s!"Invalid file name: {path}")
    let parent := path.parent.getD "."
    if let .create := missing then IO.FS.createDirAll parent
    return ⟨(← IO.FS.realPath parent) / name, none⟩
  | .error other => throw other

def checked (path : FilePath) (expected : Option String)
    (prior : Option FilePath := none) (missing := Missing.keep) : IO FilePath := do
  let some dest := select expected prior (← observe path missing) |
    throw (IO.userError s!"File changed since it was read: {path}")
  return dest

def prepare (path : FilePath) (expected : Option String) : IO FilePath :=
  checked path expected none (if expected.isSome then .keep else .create)

/-- Check again after flushing. OS paths and file contents must remain
    stable between this observation and the rename. -/
def commit (path dest stage : FilePath) (expected : Option String)
    (mode : Option IO.FileRight) : IO Unit := do
  let verified ← checked path expected (some dest) .resolve
  if let some rights := mode then IO.setAccessRights stage rights
  IO.FS.rename stage verified

end WriteGuard

/-- An exclusive staging file in the same directory. For private content set
    restrictive permissions before writing. A new, empty-config editor template
    uses the default creation mode and process umask. -/
def replaceFile (path : System.FilePath) (expected : Option String) (content : String)
    (mode : Option IO.FileRight) : IO Unit := do
  let dest ← WriteGuard.prepare path expected
  let dir := dest.parent.getD "."
  let stage := dir / s!".vnpm-{← IO.Process.getPID}-{← IO.monoNanosNow}"
  let handle ← IO.FS.Handle.mk stage .writeNew
  try
    if mode.isSome then IO.setAccessRights stage { user := { read := true, write := true } }
    handle.putStr content
    handle.flush
    WriteGuard.commit path dest stage expected mode
  catch err =>
    IO.FS.removeFile stage
    throw err

def removeFileIfPresent (path : System.FilePath) (expected : Option String) : IO Unit := do
  let _ ← WriteGuard.checked path expected
  if expected.isSome then IO.FS.removeFile path

/-- For an existing manifest use the existing inode and its permissions, like
    package-json's writeFile. A process or I/O failure can interrupt this write. -/
def updateFile (path : System.FilePath) (expected content : String) : IO Unit := do
  let dest ← WriteGuard.checked path (some expected)
  IO.FS.writeFile dest content

end Vnpm.Runtime
