import Vnpm.Install.Extract
import Vnpm.Runtime.Transaction
import Vnpm.Runtime.Archive

namespace Vnpm.Runtime.Extract

open Install.Extract System

def processMask : IO Nat := do
  let status ← IO.FS.readFile "/proc/self/status"
  let some mask := (status.splitOn "\n").find? (·.startsWith "Umask:") |
    throw (IO.userError "Missing process umask")
  let raw := (mask.dropPrefix "Umask:").trimAscii.toString
  let some n := Vnpm.Archive.Tar.number raw.toUTF8 0 raw.length |
    throw (IO.userError "Malformed process umask")
  return n

structure PackageFiles where
  pkg : Json
  files : Array Member

def decode (source : Source) (mask processMask : Nat) (forceBins : Bool)
    (allowGitIgnore := false) (minimum := 0o666)
    (manifest : Array Vnpm.Archive.Entry → Except String Json := Vnpm.Archive.Tar.manifest) :
    IO (Except String PackageFiles) := do
  let data ← Archive.read source.payload.data
  return do
    let entries ← data
    let pkg ← manifest entries
    let files ← members entries pkg mask processMask forceBins allowGitIgnore minimum
    return ⟨pkg, files⟩

/-- Extract beneath a newly created private directory. Tar links and
    special entries never reach the member list. Refuse file/directory
    collisions or unobserved entries instead of following them. -/
def writeInto (root : FilePath) (files : Array Member) (permissions : Option Nat := none) : IO Unit := do
  let mut seen : Std.HashSet String := {}
  for file in files do
    let mut dest := root
    for part in file.path.parts.dropLast do
      dest := dest / part
      match ← Transaction.kind dest with
      | some .dir => pure ()
      | none =>
        IO.FS.createDir dest
        if let some mode := permissions then IO.Prim.setAccessRights dest (mode % 512).toUInt32
      | _ => throw (IO.userError s!"Unsafe directory in package: {file.path.text}")
    let path := root / file.path.text
    if seen.contains file.path.text then
      unless (← Transaction.kind path) == some .file do throw (IO.userError "Changed archive member")
      IO.FS.removeFile path
    let handle ← IO.FS.Handle.mk path .writeNew
    handle.write file.bytes
    handle.flush
    IO.Prim.setAccessRights path (file.mode % 512).toUInt32
    seen := seen.insert file.path.text

def write (root : FilePath) (files : Array Member) : IO Unit := do
  IO.FS.createDir root
  writeInto root files

end Vnpm.Runtime.Extract
