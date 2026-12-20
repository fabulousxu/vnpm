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

/-- A private staging file is created exclusively in the same directory. Make
    the final mode visible only after all bytes have been written. -/
def replaceFile (path : System.FilePath) (expected : Option String) (content : String)
    (mode : IO.FileRight) : IO Unit := do
  ensureUnchanged path expected
  let dest ← if expected.isSome then IO.FS.realPath path else pure path
  let dir := dest.parent.getD "."
  IO.FS.createDirAll dir
  let stage := dir / s!".vnpm-{← IO.Process.getPID}-{← IO.monoNanosNow}"
  let handle ← IO.FS.Handle.mk stage .writeNew
  try
    IO.setAccessRights stage { user := { read := true, write := true } }
    handle.putStr content
    handle.flush
    ensureUnchanged path expected
    IO.setAccessRights stage mode
    IO.FS.rename stage dest
  catch err =>
    IO.FS.removeFile stage
    throw err

def removeFileIfPresent (path : System.FilePath) (expected : Option String) : IO Unit := do
  ensureUnchanged path expected
  if expected.isSome then IO.FS.removeFile path

end Vnpm.Runtime
