import Vnpm.Install.Link
import Vnpm.Runtime.Extract

namespace Vnpm.Runtime

open Config Graph Install.BinLinks

def symlink (target : String) (path : System.FilePath) : IO Unit := do
  if target.isEmpty || target.contains '\x00' then throw (IO.userError "Invalid link target")
  let result ← IO.Process.output {
    cmd := "/usr/bin/ln", args := #["-sT", "--", target, path.toString], inheritEnv := false}
  if result.exitCode != 0 then throw (IO.userError result.stderr)

namespace Executables

def readTarget (path : System.FilePath) : IO String := do
  let proc ← IO.Process.output {
    cmd := "/usr/bin/readlink", args := #["-n", "--", path.toString], inheritEnv := false}
  if proc.exitCode != 0 then throw (IO.userError proc.stderr)
  return proc.stdout

inductive Source where
  | managed (tx : Transaction.Session)
  | readOnly (dir : System.FilePath)

def Source.root : Source → System.FilePath
  | .managed tx => tx.root
  | .readOnly dir => dir

/-- Replace a regular file instead of applying chmod through a link.
    Retain the original bytes and permissions in the transaction log. -/
def Source.fix (src : Source) (rel : String) (mask : Nat) : IO Unit := do
  let path := src.root / rel
  let size := (← path.symlinkMetadata).byteSize.toNat
  if size > Archive.limit then throw (IO.userError "Executable exceeds archive limit")
  let some prior := (← Pack.modes src.root [rel])[0]? | throw (IO.userError "Missing bin mode")
  let bytes ← IO.FS.readBinFile path
  let next := repair bytes
  let bits := mode prior mask
  if prior == bits && next == bytes then return
  let .managed tx := src | throw (IO.userError s!"Refusing to modify external executable: {path}")
  let staged ← tx.fresh
  let dest := tx.root / staged
  let handle ← IO.FS.Handle.mk dest .writeNew
  handle.write next
  handle.flush
  IO.Prim.setAccessRights dest bits.toUInt32
  tx.publish staged rel

def fix (tx : Transaction.Session) (rel : String) (mask : Nat) : IO Unit :=
  (Source.managed tx).fix rel mask

def createFrom (tx : Transaction.Session) (scripts : Source) (entry : Entry) (mask : Nat) : IO Unit := do
  let rel := entry.destination
  let src := entry.script
  unless safe rel && safe src do throw (IO.userError s!"Unsafe bin paths: {src}, {rel}")
  if ["package.json","package-lock.json","npm-shrinkwrap.json","yarn.lock",".npmrc",
      "node_modules/.package-lock.json"].contains src then
    throw (IO.userError s!"Refusing project metadata as a bin: {src}")
  if !(← Transaction.parents scripts.root src) then return
  -- directories.bin also publishes directory names. Link those paths
  -- without reading their contents or treating them as script files.
  let repairFile ← match ← Transaction.kind (scripts.root / src) with
    | none => return
    | some .file => pure true
    | some .dir => pure false
    | _ => throw (IO.userError s!"Unsafe bin file: {src}")
  if ← Transaction.parents tx.root rel then
    match ← Transaction.kind (tx.root / rel) with
    | some .symlink =>
      if (← readTarget (tx.root / rel)) == entry.target then return
    | some .dir => throw (IO.userError s!"Refusing to replace a directory with a bin: {rel}")
    | _ => pure ()
  let staged ← tx.fresh
  symlink entry.target (tx.root / staged)
  tx.publish staged rel
  if repairFile then scripts.fix src mask

def createAt (tx scripts : Transaction.Session) (entry : Entry) (mask : Nat) : IO Unit :=
  createFrom tx (.managed scripts) entry mask

def create (tx : Transaction.Session) (entry : Entry) (mask : Nat) : IO Unit :=
  createAt tx tx entry mask

/-- The two rebuild queues share only the destinations already claimed in
    this transaction. Ordinary installs never grant external write access. -/
def build (tx : Transaction.Session) (t : Tree) (nodes : List Node)
    (claimed : IO.Ref (Std.HashSet String)) (authorized : List String := [])
    (sources : Graph.Map Transaction.Session := {}) : IO Unit := do
  let root := tx.root.toString
  let mask ← Extract.processMask
  let (winners,seen) := batchPlan root t nodes (← claimed.get)
  claimed.set seen
  for row in winners do
    let some (how,entry) := Install.Link.binSource root row authorized |
      throw (IO.userError ("Unexpected external executable path: " ++ row.entry.script))
    match how with
    | .project => create tx entry mask
    | .readOnly =>
      Transaction.requireRoot row.owner
      createFrom tx (.readOnly row.owner) entry mask
    | .explicitRoot =>
      let some source := sources[row.owner]? | throw (IO.userError "Missing explicit link session")
      createAt tx source entry mask

end Executables
end Vnpm.Runtime
