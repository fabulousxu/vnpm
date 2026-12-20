import Vnpm.Runtime.Transaction
import Vnpm.Proofs.Transaction

namespace Tests.Transaction

open Vnpm.Runtime.Transaction Vnpm.Install.Transaction System

def check (ok : Bool) (msg : String) : IO Unit :=
  unless ok do throw (IO.userError ("transaction: " ++ msg))

def link (target path : FilePath) : IO Unit := do
  let out ← IO.Process.output {
    cmd := "/usr/bin/ln", args := #["-s","--",target.toString,path.toString], inheritEnv := false}
  unless out.exitCode == 0 do throw (IO.userError out.stderr)

def before (count : IO.Ref Nat) (index : Nat) (_ : Action) : IO Unit := do
  let i ← count.get
  count.set (i+1)
  if i == index then throw (IO.userError "injected failure")

def performBatch (s : Session) : IO Unit := do
  s.write [⟨"package.json", some "old", "new"⟩, ⟨"package-lock.json", none, "lock"⟩]
  let stage ← s.fresh
  IO.FS.createDir (s.root / stage)
  IO.FS.writeFile (s.root / stage / "index.js") "installed"
  s.publish stage "node_modules/@scope/pkg"
  s.retire "node_modules/old"
  s.retire "node_modules/alias"

def prepare (temp : FilePath) : IO FilePath := do
  let root := temp / "project"
  IO.FS.createDirAll (root / "node_modules/old")
  IO.FS.writeFile (root / "package.json") "old"
  IO.Prim.setAccessRights (root / "package.json") 0o640
  IO.FS.writeFile (root / "node_modules/old/data") "old-pkg"
  IO.FS.writeFile (temp / "outside") "original"
  link "../../outside" (root / "node_modules/alias")
  return root

def restored (root : FilePath) : IO Unit := do
  check ((← read? root "package.json") == some "old") "manifest not restored"
  check ((← read? root "package-lock.json").isNone) "new lock not removed"
  check ((← read? root "node_modules/old/data") == some "old-pkg") "directory not restored"
  check ((← kind (root / "node_modules/@scope")).isNone) "rollback left parent"
  check ((← kind (root / "node_modules/alias")) == some .symlink) "link not restored"
  check ((← root.readDir).size == 2) "staging left behind"

def run : IO Unit := do
  let count ← IO.mkRef 0
  IO.FS.withTempDir fun temp => do
    let root ← prepare temp
    withSession root performBatch (before count 1000)
    check ((← read? root "package.json") == some "new") "manifest"
    check ((← read? root "package-lock.json") == some "lock") "new lock"
    check ((← read? root "node_modules/@scope/pkg/index.js") == some "installed") "new package"
    check ((← kind (root / "node_modules/old")).isNone) "retired directory"
    check ((← kind (root / "node_modules/alias")).isNone) "retired symlink"
    check ((← IO.FS.readFile (temp / "outside")) == "original") "symlink target changed"
    check ((← Vnpm.Runtime.Pack.modes root ["package.json"]) == #[0o640]) "manifest mode"
    check ((← root.readDir).size == 3) "unfinished commit"
  let size ← count.get
  check (size == 7) "unexpected operation count"
  IO.FS.withTempDir fun temp => do
    let root ← prepare temp
    let result ← withSession root (reject := fun r => r.1 != 0) fun tx => do
      performBatch tx
      return (7, "script failure")
    check (result == (7, "script failure")) "structured failure lost"
    restored root
  for i in [:size + 1] do
    IO.FS.withTempDir fun temp => do
      let root ← prepare temp
      let counter ← IO.mkRef 0
      let op := fun s => do
        performBatch s
        if i == size then throw (IO.userError "injected failure")
      let .error e ← (withSession root op (before counter i)).toBaseIO |
        throw (IO.userError "injected failure ignored")
      check (e.toString.contains "injected failure") e.toString
      restored root
      check ((← IO.FS.readFile (temp / "outside")) == "original") "changed link destination"
  IO.FS.withTempDir fun temp => do
    let root ← prepare temp
    link ".." (root / "outside")
    for w in [Write.mk "package.json" (some "stale") "bad", ⟨"../outside", none, "bad"⟩,
               ⟨"outside/outside", some "original", "bad"⟩, ⟨"node_modules/alias", some "original", "bad"⟩,
               ⟨"node_modules/../package.json", some "old", "bad"⟩] do
      let .error _ ← (withSession root (fun s => s.write [w])).toBaseIO |
        throw (IO.userError s!"accepted unsafe replacement {w.rel}")
    check ((← IO.FS.readFile (temp / "outside")) == "original") "outside modified"
    IO.FS.removeFile (root / "outside")
    restored root
  IO.FS.withTempDir fun temp => do
    let root ← prepare temp
    let op := fun (s : Session) => do
      s.retire "package.json"
      IO.FS.writeFile (s.root / "package.json") "concurrent"
      throw (α := Unit) (IO.userError "abort")
    let .error e ← (withSession root op).toBaseIO | throw (IO.userError "rollback failure ignored")
    check (e.toString.contains "Backups retained") "unreported collision"
    let some dir := (← root.readDir).find? (·.fileName.startsWith ".vnpm-") |
      throw (IO.userError "backup deleted after rollback collision")
    let #[file] ← dir.path.readDir | throw (IO.userError "expected one backup")
    check ((← IO.FS.readFile file.path) == "old" && (← read? root "package.json") == some "concurrent")
      "rollback clobbered file"
  IO.println "Install transaction, every interrupted prefix, stale writes, symlink guards and backup recovery passed."

end Tests.Transaction
