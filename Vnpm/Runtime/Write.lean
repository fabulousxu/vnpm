import Vnpm.Runtime.Files

namespace Vnpm.Runtime

/-- Compare against the unexpanded contents we actually read. A failed read is
    not permission to overwrite a file. This check does not serialize writers. -/
private def ensureUnchanged (path : System.FilePath) (expected : Option String) : IO Unit := do
  let actual ← match ← path.symlinkMetadata.toBaseIO with
    | .ok info =>
      unless info.type == .file || (info.type == .symlink && (← isFile path.toString)) do
        throw (IO.userError s!"Not a regular file: {path}")
      pure (some (← IO.FS.readFile path))
    | .error (.noFileOrDirectory ..) => pure none
    | .error other => throw other
  unless actual == expected do throw (IO.userError s!"File changed since it was read: {path}")

/-- An exclusive staging file in the same directory. For private content set
    restrictive permissions before writing. A new, empty-config editor template
    uses the default creation mode and process umask. -/
def replaceFile (path : System.FilePath) (expected : Option String) (content : String)
    (mode : Option IO.FileRight) : IO Unit := do
  ensureUnchanged path expected
  let dest ← if expected.isSome then IO.FS.realPath path else pure path
  let dir := dest.parent.getD "."
  IO.FS.createDirAll dir
  let stage := dir / s!".vnpm-{← IO.Process.getPID}-{← IO.monoNanosNow}"
  let handle ← IO.FS.Handle.mk stage .writeNew
  try
    if mode.isSome then IO.setAccessRights stage { user := { read := true, write := true } }
    handle.putStr content
    handle.flush
    ensureUnchanged path expected
    if let some rights := mode then IO.setAccessRights stage rights
    IO.FS.rename stage dest
  catch err =>
    IO.FS.removeFile stage
    throw err

def removeFileIfPresent (path : System.FilePath) (expected : Option String) : IO Unit := do
  ensureUnchanged path expected
  if expected.isSome then IO.FS.removeFile path

/-- For an existing manifest use the existing inode and its permissions, like
    package-json's writeFile. A process or I/O failure can interrupt this write. -/
def updateFile (path : System.FilePath) (expected content : String) : IO Unit := do
  ensureUnchanged path (some expected)
  IO.FS.writeFile path content

end Vnpm.Runtime
