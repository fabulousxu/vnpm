import Tests.Transaction
import Vnpm.Proofs.Assign

namespace Tests.Replacement

open Vnpm Vnpm.Graph Vnpm.Install Vnpm.Install.Transaction
open Vnpm.Runtime.Transaction System

def check := Tests.Transaction.check

def node (name version : String) : Node :=
  {Node.create "/test" (Location.dependency "" name) (.obj [("version",.str version)]) with parent := some ""}

def todo : IO (List Materialize.Task) := do
  let edits : Array Install.Diff.Edit := #[
    .add (node "a" "1"), .change (node "b" "1") (node "b" "2"),
    .remove (node "c" "1"), .remove (node "absent" "1")]
  let .ok tasks := Materialize.tasks {changes := edits.map (Install.Diff.Change.mk · "")} |
    throw (IO.userError "invalid assignment test plan")
  return tasks

def initial (root : FilePath) : IO Unit := do
  IO.FS.createDir (root / "node_modules")
  for name in ["b","c","keep"] do IO.FS.writeFile (root / "node_modules" / name) ("old-" ++ name)

def execute (tx : Session) : IO Unit := do
  let mut jobs := #[]
  let mut before : Store String := fun _ => .empty
  for name in ["b","c","keep"] do before := put before ("node_modules/" ++ name) (.item ("old-" ++ name))
  for task in ← todo do
    let mut staged := none
    if let some pkg := task.edit.desired? then
      let name ← tx.fresh
      let bytes := "new-" ++ pkg.name
      IO.FS.writeFile (tx.root / name) bytes
      staged := some name
      before := put before name (.item bytes)
    let .ok assignment := task.assign staged | throw (IO.userError "valid install task rejected")
    let replacement ← tx.replace assignment
    jobs := jobs.push replacement
  let actions := jobs.toList.flatMap Replacement.actions
  check (actions == (← tx.journal.get).toList && actions.length == 4) "planned vs executed moves"
  let some predicted := Install.Transaction.run before actions | throw (IO.userError "unexecutable transaction model")
  let paths := jobs.toList.flatMap Replacement.paths
  check (paths.eraseDups.length == paths.length) "aliased backup"
  for path in "node_modules/keep" :: paths do
    let actual ← Runtime.Transaction.read? tx.root path
    check (predicted path == ((actual.map Slot.item).getD .empty)) ("operation model " ++ path)

def run : IO Unit := do
  let [added,_,removed,_] ← todo | throw (IO.userError "unexpected install task count")
  check ((added.assign none).toOption.isNone) "accepted unstaged add"
  check ((removed.assign (some "file")).toOption.isNone) "published for removal"
  let mismatched : Materialize.Task := {added with edit := .change added.edit.node (node "other" "1")}
  check ((mismatched.assign (some "file")).toOption.isNone) "accepted destination substitution"
  for i in [:6] do
    IO.FS.withTempDir fun temp => do
      let root ← IO.FS.realPath temp
      initial root
      let op := fun tx => do
        execute tx
        if i == 4 then throw (IO.userError "injected failure")
      let counter ← IO.mkRef 0
      let result ← (withSession root op (Tests.Transaction.before counter i)).toBaseIO
      if i < 5 then
        let .error e := result | throw (IO.userError "injected error lost")
        check (e.toString.contains "injected failure") e.toString
      else if let .error e := result then throw e
      let expected := if i < 5 then [("b","old-b"),("c","old-c")] else [("a","new-a"),("b","new-b")]
      for (name,bytes) in ("keep","old-keep") :: expected do
        check ((← read? root ("node_modules/" ++ name)) == some bytes) "wrong destination after batch"
      check ((← root.readDir).size == 1 && (← (root / "node_modules").readDir).size == 3) "leftover files"
  IO.println "Compared planned moves to real assignments and rolled back all five interrupted prefixes."

end Tests.Replacement
