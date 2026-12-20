import Vnpm.Install.Isolated.Sweep
import Vnpm.Runtime.BinLinks

namespace Vnpm.Runtime.StoreCleanup

open Graph Install.Isolated

def directory (tx : Transaction.Session) (rel : String) : IO Bool := do
  unless Install.BinLinks.safe rel do throw (IO.userError s!"Unsafe sweep path: {rel}")
  if !(← Transaction.parents tx.root rel) then return false
  match ← Transaction.kind (tx.root / rel) with
  | none => return false
  | some .dir => return true
  | _ => throw (IO.userError s!"Unsafe sweep directory: {rel}")

def stale (tx : Transaction.Session) (dir name : String) (valid : Locations) (store : Bool) : IO Bool := do
  if valid.contains name then return false
  unless Install.BinLinks.safe name do throw (IO.userError s!"Unsafe package name: {name}")
  let file := tx.root / dir / name
  let kind ← Transaction.kind file
  if store then return kind == some .dir || kind == some .symlink
  let entry ← match kind with
    | some .dir => pure (Existing.directory (← (file / "package.json").pathExists))
    | some .symlink => pure (Existing.link (← Executables.readTarget file))
    | _ => pure Existing.other
  return orphan tx.root.toString file.toString valid name entry

def sweepDirectory (tx : Transaction.Session) (dir : String) (valid : Locations) (store : Bool) : IO Unit := do
  if !(← directory tx dir) then return
  for entry in ← (tx.root / dir).readDir do
    let name := entry.fileName
    if name.startsWith "." then continue
    let rel := Location.join dir name
    if name.startsWith "@" then
      if !(← directory tx rel) then continue
      let mut removed := false
      for child in ← (tx.root / rel).readDir do
        let key := Location.join name child.fileName
        if ← stale tx dir key valid store then
          tx.retire (Location.join dir key)
          removed := true
      if removed && (← (tx.root / rel).readDir).isEmpty then tx.retire rel
    else if ← stale tx dir name valid store then tx.retire rel

def bins (tx : Transaction.Session) (dir : String) (kept : Kept) : IO Unit := do
  let rel := Location.join dir ".bin"
  if !(← directory tx rel) then return
  for file in ← (tx.root / rel).readDir do
    let name := file.fileName
    if (← Transaction.kind file.path) != some .symlink then continue
    if staleBin kept name (← file.path.pathExists) then tx.retire (Location.join rel name)

def run (tx : Transaction.Session) (plan : Sweep) : IO Unit := do
  sweepDirectory tx "node_modules/.store" plan.keys true
  for (dir,kept) in plan.directories do
    -- A file: target outside the project is never a sweep authority.
    if !Install.BinLinks.safe dir then continue
    sweepDirectory tx dir kept.names false
    bins tx dir kept

end Vnpm.Runtime.StoreCleanup
