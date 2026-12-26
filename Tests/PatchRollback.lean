import Vnpm.Commands.PatchUpdate
import Vnpm.Proofs.PatchRollback
import Tests.PatchRebase

namespace Tests.PatchRollback

open Vnpm Vnpm.CLI Vnpm.Runtime Vnpm.PatchCommand System

private def patch := "patches/patch-me@1.0.0.patch"
private def original := "{\"name\":\"root\",\"version\":\"1.0.0\"}\n"
private def strict := Lifecycle.Implicit.snapshot true {}
private def cfg := Config.Layers.set {} .cli {bindings := [("json",.flag true)]}
private def refusal := BuildLog.strictError cfg ["  patch-me@1.0.0 (install)"] "unreviewed scripts"

private def summary (result : Result) : String :=
  (((Json.parse result.stdout).toOption.getD .null).get "error").text "summary"

private def prepare (root : FilePath) : IO (List Transaction.Write) := do
  IO.FS.writeFile (root / "package.json") original
  IO.FS.writeFile (root / "package-lock.json") "{\"lockfileVersion\":3}"
  let .ok pkg ← readDocument cfg root.toString | throw (IO.userError "patch manifest")
  return [⟨patch, none, "new patch"⟩,
    manifest pkg [Resolver.Patches.selector "patch-me@1.0.0" (.str patch)]]

-- test/lib/commands/patch.js #10: force the real rollback to encounter
-- a new occupant. The install backup must still be available for recovery.
private def rejectedInstall (root : FilePath) : IO Reification := observeReify cfg fun record => do
  let observer : Reify.Observer := {rollbackFailed := record}
  IO.FS.writeFile (root / "installed") "before"
  try
    let _ ← Transaction.withSessionObserved root (failed := observer.failed)
        (reject := Reify.rejected) (recovered := observer.recovered) fun tx => do
      tx.retire "installed"
      IO.FS.writeFile (root / "installed") "another writer"
      return .error refusal
    throw (IO.userError "rollback collision not detected")
  catch err =>
    unless err.toString.contains "Backups retained" do throw err
    return commandError cfg "EINSTALL" err.toString

private def installationRollback : IO Unit := IO.FS.withTempDir fun root => do
  let writes ← prepare root
  let restore := fun w => Transaction.withSession root (·.restoreFiles [w])
  let result ← writeAndReify cfg root strict writes [] (rejectedInstall root) restore
  let some saved := (← root.readDir).find? (·.fileName.startsWith ".vnpm-") |
    throw (IO.userError "missing retained backup")
  let #[file] ← saved.path.readDir | throw (IO.userError "lost prior installation")
  unless result.errorCode == "EREIFYROLLBACK" && result.errorDetails == [("cause", refusal.errorCode)] &&
      (summary result).contains saved.path.toString &&
      (← IO.FS.readFile file.path) == "before" && (← IO.FS.readFile (root / "installed")) == "another writer" &&
      (← IO.FS.readFile (root / "package.json")) == original &&
      (← IO.FS.readFile (root / "package-lock.json")) == "{\"lockfileVersion\":3}" &&
      (← Transaction.read? root patch).isNone do
    throw (IO.userError s!"install rollback lost the cause or metadata: {repr result}")

-- #11: the snapshot read precedes all metadata writes and installation.
private def readFailure : IO Unit := IO.FS.withTempDir fun root => do
  let _ ← prepare root
  let some doc := lookupDoc? "" "patch" | throw (IO.userError "patch command doc")
  let config := cfg.set .cli {bindings := [("json",.flag true),("strict-allow-scripts",.flag true)]}
  let loaded : Loaded := {ctx := default, config, paths := ⟨root.toString,root.toString⟩}
  unless Lifecycle.Reify.strict loaded.config do throw (IO.userError "strict review disabled")
  let .ok pkg ← readDocument cfg root.toString | throw (IO.userError "original package")
  let change := Patch.Registration.commit [] ⟨"patch-me","1.0.0"⟩ patch .null
  let failure := IO.Error.permissionDenied (some (root / patch).toString) 13 "cannot inspect patch"
  let .error result ← (saveWithSnapshot loaded doc pkg change patch "diff" (throw failure)).run |
    throw (IO.userError "read failure was ignored")
  unless result == commandError config "EACCES" "cannot inspect patch" &&
      (← IO.FS.readFile (root / "package.json")) == original &&
      (← IO.FS.readFile (root / "package-lock.json")) == "{\"lockfileVersion\":3}" &&
      (← Transaction.read? root patch).isNone do
    throw (IO.userError s!"patch read failure: {repr result}")

-- #12: fail only the removal of the new patch. The next inverse must run.
private def removalFailure : IO Unit := IO.FS.withTempDir fun root => do
  let writes ← prepare root
  let fail := fun (a : Install.Transaction.Action) => do
    if a.paths.contains patch then
      throw (IO.Error.permissionDenied (some (root / patch).toString) 13 "cannot remove patch")
  let restore := fun w => Transaction.withSession root (·.restoreFiles [w]) fail
  let result ← writeAndReify cfg root strict writes [] (pure ⟨refusal,none⟩) restore
  let path := (root / patch).toString
  let message := "Failed to roll back patch changes:\n  Unable to restore " ++ path ++
    ": cannot remove patch\nRestore these files manually, for example from version control."
  unless result.errorCode == "EPATCHROLLBACK" && summary result == message &&
      result.errorDetails == [("cause","ESTRICTALLOWSCRIPTS"),("restore " ++ path,"EACCES")] &&
      (← IO.FS.readFile (root / "package.json")) == original &&
      (← Transaction.read? root patch) == some "new patch" do
    throw (IO.userError s!"patch metadata recovery: {repr result}")

-- Also retain the order and reason of both failures, without overwriting
-- either file or losing the original installation rejection.
private def multipleFailures : IO Unit := IO.FS.withTempDir fun root => do
  let writes ← prepare root
  let [_,doc] := writes | throw (IO.userError "missing patch metadata")
  let fail := fun (a : Install.Transaction.Action) => do
    if a.paths.contains patch then
      throw (IO.Error.permissionDenied (some (root / patch).toString) 13 "cannot remove patch")
    if a.paths.contains doc.rel then
      throw (IO.Error.permissionDenied (some (root / doc.rel).toString) 1 "cannot restore manifest")
  let restore := fun w => Transaction.withSession root (·.restoreFiles [w]) fail
  let result ← writeAndReify cfg root strict writes [] (pure ⟨refusal,none⟩) restore
  let p := (root / patch).toString
  let m := (root / doc.rel).toString
  let message := "Failed to roll back patch changes:\n  Unable to restore " ++ p ++
    ": cannot remove patch\n  Unable to restore " ++ m ++
    ": cannot restore manifest\nRestore these files manually, for example from version control."
  unless result.errorCode == "EPATCHROLLBACK" && summary result == message &&
      result.errorDetails == [("cause","ESTRICTALLOWSCRIPTS"),("restore " ++ p,"EACCES"),
        ("restore " ++ m,"EPERM")] &&
      (← IO.FS.readFile (root / "package.json")) == doc.content &&
      (← Transaction.read? root patch) == some "new patch" do
    throw (IO.userError s!"multiple patch failures: {repr result}")

-- #13: unrelated failures propagate, even when the message mentions strict mode.
private def unrelated : IO Unit := IO.FS.withTempDir fun root => do
  let writes ← prepare root
  let other := commandError cfg "EOTHER" "reify failed"
  for result in [other, commandError cfg "EREIFYROLLBACK" "ESTRICTALLOWSCRIPTS"] do
    let out ← observeReify cfg (fun _ => pure result)
    let kept ← recoverChange cfg root strict writes out (fun _ => throw (IO.userError "unexpected inverse"))
    unless kept == result do throw (IO.userError "unrelated reify error changed")
  let result ← writeAndReify cfg root strict writes [] (observeReify cfg (fun _ => pure other))
    (fun _ => throw (IO.userError "unexpected inverse"))
  unless result == other && (← Transaction.read? root patch) == some "new patch" do
    throw (IO.userError "unrelated reify error lost")

-- #58 and #59: inject only the final failed fs.rm. Use the real Git
-- three-way merge and, on success, publish the actual selector and patch.
private def cleanupFailure (drift : Bool) : IO Unit := IO.FS.withTempDir fun root => do
  let name := if drift then "upd-drift-rm" else "upd-exact-rm"
  let key := name ++ "@1.0.0"
  let path := "patches/" ++ key ++ ".patch"
  let entry := Resolver.Patches.selector key (.str path)
  let old := if drift then "real\n" else "a\nb\nc\n"
  let next := if drift then "real2\n" else "a\nb\nCC\n"
  let input := fun text => do
    let file ← Tests.PatchRebase.input "index.js" text
    return (⟨.null, #[file]⟩ : Extract.PackageFiles)
  let patchText := "--- a/index.js\t\n+++ b/index.js\t\n@@ -1,1 +1,1 @@\n" ++
    if drift then "-NOT-THE-REAL-LINE\n+changed\n" else "-a\n+AA\n"
  let attempted ← IO.mkRef none
  let remove := fun (dir : FilePath) => do
    attempted.set (some dir)
    throw (IO.Error.unsatisfiedConstraints 39 "ENOTEMPTY: directory not empty")
  let result ← Runtime.PatchRebase.runWithCleanup cfg (← input old) (← input next)
    patchText.toUTF8 (Patch.Registration.marker entry) remove
  let some kept ← attempted.get | throw (IO.userError "cleanup was never attempted")
  unless ← (kept / "repo" / ".git").isDir do throw (IO.userError "wrong cleanup target")
  IO.FS.removeDirAll kept
  if drift then
    let .ok (.stale cause) := result | throw (IO.userError "cleanup masked a stale patch")
    let err := stale cfg name "1.0.0" cause
    unless err.errorCode == "EPATCHBASE" && cause == "patch could not be applied to index.js" do
      throw (IO.userError "lost patch failure")
  else
    let .ok (.merged diff) := result | throw (IO.userError "cleanup masked a successful rebase")
    let manifest := Json.obj [("name", .str "root-project"), ("version", .str "1.0.0"),
      ("patchedDependencies", .obj [(key, .str path)])]
    IO.FS.createDir (root / "patches")
    IO.FS.writeFile (root / path) patchText
    IO.FS.writeFile (root / "package.json") (manifest.render "")
    let ctx : Config.Context := {
      cwd := root.toString, home := (root / "home").toString,
      appRoot := (root / "npm").toString, nodeExe := ← Runtime.currentNode, env := []}
    let options : Config.Bindings := [("prefix", .text ctx.cwd), ("offline", .flag true),
      ("ignore-scripts", .flag true), ("json", .flag true), ("audit", .flag false)]
    let .ok loaded ← Runtime.load ctx {positional := ["patch"], options} |
      throw (IO.userError "patch update config")
    let some doc := lookupDoc? "" "patch" | throw (IO.userError "patch command doc")
    let .ok pkg ← readDocument loaded.config ctx.cwd | throw (IO.userError "patch update document")
    let outcome ← match ← (changes loaded doc pkg entry ⟨name,"2.0.0"⟩ (some ["1.0.0"]) diff).run with
      | .ok result => pure result
      | .error e => throw (IO.userError s!"metadata update after cleanup failure: {repr e}")
    let .ok updated ← readDocument loaded.config ctx.cwd | throw (IO.userError "patch update result")
    let target := name ++ "@2.0.0"
    let newPath := "patches/" ++ target ++ ".patch"
    unless outcome.exitCode == 0 && ((updated.content.get "patchedDependencies").fields ==
        [(target, .str newPath)]) && (← Transaction.read? root path).isNone &&
        (← Transaction.read? root newPath) == some diff && diff.contains "-a\n+AA\n" do
      throw (IO.userError s!"patch did not survive cleanup failure: {repr outcome}")

def run : IO Unit := do
  installationRollback
  readFailure
  removalFailure
  multipleFailures
  unrelated
  cleanupFailure true
  cleanupFailure false

end Tests.PatchRollback
