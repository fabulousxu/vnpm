import Vnpm.Archive.PackPlan
import Vnpm.Runtime.Pack
import Vnpm.Runtime.Stamp
import Vnpm.CLI.PackageError

namespace Vnpm.Runtime.PackOutput

open CLI Config

private def rights (mode shift : Nat) : IO.AccessRight :=
  {read := mode.testBit (shift + 2), write := mode.testBit (shift + 1), execution := mode.testBit shift}

private def permissions (mode : Nat) : IO.FileRight :=
  {user := rights mode 6, group := rights mode 3, other := rights mode 0}

private def unsafeTarget (cfg : Layers) (path : String) :=
  commandError cfg "EPACKUNSAFE" ("Refusing unsafe pack destination: " ++ path)

/-- A sibling staging file avoids truncating hard links to other files.
    Refuse symlinks rather than following them. As for transactions the
    caller must keep the parent tree stable during the operation. -/
def write (cfg : Layers) (dir : System.FilePath) (name : Vnpm.Archive.Path) (data : ByteArray) :
    IO (Except Result Unit) := do
  let target := dir / name.text
  let file := target.toString
  let mut old := none
  let notDir := CLI.PackageError.openError cfg file "ENOTDIR" "not a directory" 20
  if name.parts.length != 1 then return .error (unsafeTarget cfg file)
  match ← dir.symlinkMetadata.toBaseIO with
  | .error (.noFileOrDirectory ..) => return .error (CLI.PackageError.missing cfg file false)
  | .error (.inappropriateType ..) => return .error notDir
  | .error e => throw e
  | .ok info =>
    if info.type == .symlink || (← IO.FS.realPath dir) != dir then return .error (unsafeTarget cfg file)
    if info.type != .dir then return .error notDir
  match ← target.symlinkMetadata.toBaseIO with
  | .ok info =>
    if info.type == .dir then
      return .error (CLI.PackageError.openError cfg file "EISDIR" "illegal operation on a directory" 21)
    if info.type != .file then return .error (unsafeTarget cfg file)
    let some mode := (← Pack.modes dir [name.text])[0]? | return .error (unsafeTarget cfg file)
    old := some (permissions mode)
  | .error (.noFileOrDirectory ..) => pure ()
  | .error e => throw e
  let stage := dir / (".vnpm-" ++ (← uuid))
  let handle ← IO.FS.Handle.mk stage .writeNew
  try
    if let some mode := old then IO.setAccessRights stage mode
    handle.write data
    handle.flush
    IO.FS.rename stage target
    return .ok ()
  catch e =>
    IO.FS.removeFile stage
    throw e

end Vnpm.Runtime.PackOutput
