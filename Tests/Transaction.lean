import Vnpm.Runtime.Transaction
import Vnpm.Runtime.Hidden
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

private def checkJournal (size : Nat) : IO Unit := do
  let transfer := Action.move "source" "target"
  let src : String × Slot String := ("source", .item "data")
  let dest : String × Slot String := ("target", .empty)
  check (permit transfer [src, dest]) "fresh transfer"
  for rows in [[], [src], [dest], [dest, src], [src, dest, dest], [src, ("target", .directory)]] do
    check (!permit transfer rows) "missing, extra, reordered or occupied endpoint"
  for i in [:size + 1] do
    IO.FS.withTempDir fun temp => do
      let root ← prepare temp
      let trace ← IO.mkRef (#[] : Array Action)
      let intercept := fun (a : Action) => do
        let n := (← trace.get).size
        trace.modify (·.push a)
        if n == i then throw (IO.userError "journal interruption")
      let start ← IO.monoNanosNow
      let reports ← IO.mkRef 0
      let recovered := fun (cleanup restore : Nat) => do
        let elapsed := (← IO.monoNanosNow) - start
        check (cleanup + restore ≤ elapsed) "rollback timing overrun"
        restored root
        reports.modify (· + 1)
      withSession root (before := intercept) (reject := fun _ => true)
          (recovered := recovered) fun tx => do
        let result ← (performBatch tx).toBaseIO
        match result with
        | .ok _ => check (i == size) "expected journal interruption"
        | .error e => check (i < size && e.toString.contains "journal interruption") e.toString
        let called := (← trace.get).toList
        let done ← tx.journal.get
        check (called.length == min (i+1) size) "unexpected number of attempts"
        check (done.toList == called.take i) "journal must record only completed actions"
        check (recover done == ((called.take i).reverse.map Action.inverse)) "wrong rollback order"
      check ((← reports.get) == 1) "expected a single report after rollback"
      restored root
      check ((← IO.FS.readFile (temp / "outside")) == "original") "journal changed link target"

private def labels : IO Unit := do
  for hint in ["..", "../old", "dir/file", "\x00", String.ofList (List.replicate 88 '水')] do
    if hint == ".." then
      check (backupName "abc" (some hint) == "abc-..") "nonce missing"
    else check (backupName "abc" (some hint) == "abc") "unusable backup suffix"
  for hint in [".old-tag", "outside/path"] do
    IO.FS.withTempDir fun temp => do
      let root ← prepare temp
      IO.FS.writeFile (root / "node_modules/.old-tag") "untouched"
      withSession root (reject := fun _ => true) fun tx => do
        let tx := {tx with labels := tx.labels.insert "node_modules/old" hint}
        tx.retire "node_modules/old"
        let #[.move "node_modules/old" dst] ← tx.journal.get |
          throw (IO.userError "missing retirement")
        let [stage,name] := dst.splitOn "/" | throw (IO.userError "backup escaped staging")
        let size := if hint.contains '/' then 36 else 37 + hint.length
        check (stage == tx.staging && name.length == size &&
          (hint.contains '/' || name.endsWith hint)) "invalid backup tag"
        check ((← IO.FS.readFile (root / dst / "data")) == "old-pkg") "invalid backup content"
        check ((← IO.FS.readFile (root / "node_modules/.old-tag")) == "untouched") "label collision"
      restored root
      check ((← IO.FS.readFile (root / "node_modules/.old-tag")) == "untouched") "clobbered collision"

private def hiddenRefresh : IO Unit := do
  let rel := Vnpm.Lockfile.Options.filename {hidden := true}
  let body := "{\"name\":\"树\",\"lockfileVersion\":3,\"packages\":{}}\n"
  for old in [none, some "old", some body] do
    IO.FS.withTempDir fun temp => do
      let root ← prepare temp
      if let some prior := old then IO.FS.writeFile (root / rel) prior
      let moves ← IO.mkRef (0 : Nat)
      let pause := fun a => do
        if let Action.move _ dst := a then
          if dst == rel then
            moves.modify (· + 1)
            -- Separate staging and rename by more than Arborist's 10 ms window.
            IO.sleep 40
      let batch := fun (tx : Session) => do
        tx.write [⟨"package.json", some "old", "old"⟩, ⟨rel, old, body⟩]
        let log ← tx.journal.get
        check (log.size == (if old.isSome then 2 else 1)) "unexpected metadata replacements"
        check ((← IO.FS.readFile (root / rel)) == body) "hidden lock bytes"
        let stamp ← (root / rel).metadata
        let parent ← (root / "node_modules").metadata
        check (Vnpm.Runtime.Hidden.millis stamp.modified ≥ Vnpm.Runtime.Hidden.millis parent.modified)
          "hidden lock predates publication"
      withSession root batch (before := pause) (reject := fun _ => true)
      check ((← read? root rel) == old) "rollback did not restore hidden lock"
      withSession root batch (before := pause)
      check ((← moves.get) == 2) "unchanged hidden lock was not refreshed"
      check ((← read? root rel) == some body) "published hidden lock"

def run : IO Unit := do
  hiddenRefresh
  labels
  let count ← IO.mkRef 0
  IO.FS.withTempDir fun temp => do
    let root ← prepare temp
    withSession root performBatch (before count 1000)
      (recovered := fun _ _ => throw (IO.userError "rollback after successful commit"))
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
  checkJournal size
  for structured in [true, false] do
    IO.FS.withTempDir fun temp => do
      let root ← prepare temp
      let calls ← IO.mkRef 0
      let report := fun (_ _ : Nat) => do
        restored root
        calls.modify (· + 1)
        throw (IO.userError "observer failure")
      let op := fun tx => do
        performBatch tx
        unless structured do throw (IO.userError "install failed")
      let .error e ← (withSession root op (reject := fun _ => true) (recovered := report)).toBaseIO |
        throw (IO.userError "observer failure went unreported")
      check (e.toString.contains "observer failure") e.toString
      check ((← calls.get) == 1) "observer failure caused a second rollback"
      restored root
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
