import Tests.Transaction
import Vnpm.Proofs.Retention
import Vnpm.Runtime.Retention

namespace Tests.Retention

open Vnpm Graph

def parent := "node_modules/p"
def child := "node_modules/p/node_modules/q"
def bin := "node_modules/p/node_modules/.bin/q"

def treeAt (root : String) : IO Tree := do
  let pkg := Json.obj [("name",.str "q"),("bin",.str "run.js")]
  let .ok t := Tree.build {root, home := "/home"} [Node.create root "" (.obj []),
    Node.create root parent (.obj []), Node.create root child pkg] |
    throw (IO.userError "nested package fixture")
  return t

def replace (tx : Runtime.Transaction.Session) (t : Tree) : IO Unit := do
  let planned := Install.Retention.children t {unchanged := #[child]} {}
  let stage ← tx.fresh
  IO.FS.createDir (tx.root / stage)
  IO.FS.writeFile (tx.root / stage / "source") "after"
  let moved ← Runtime.Retention.hold tx t (planned[parent]?.getD [])
  unless moved.size == 2 do throw (IO.userError "child or bin not retained")
  tx.publish stage parent
  Runtime.Retention.restore tx moved

def attempt (stop : Option Nat) : IO Nat := IO.FS.withTempDir fun root => do
  let t ← treeAt root.toString
  let optional := {t with flags := t.flags.insert child {optional := true}}
  unless (Install.Retention.dropOnError t {} child).isNone &&
      (Install.Retention.dropOnError optional {} child).any (·.contains child) do
    throw (IO.userError "incorrect handling of failed optional")
  IO.FS.createDirAll (root / child)
  IO.FS.createDirAll (root / parent / "node_modules/.bin")
  IO.FS.writeFile (root / parent / "source") "before"
  IO.FS.writeFile (root / child / "run.js") "retained"
  Runtime.symlink "../q/run.js" (root / bin)
  let count ← IO.mkRef 0
  let result ← (Runtime.Transaction.withSession root (fun tx => do
    replace tx t
    if stop == some (← count.get) then throw (IO.userError "injected failure"))
    (Transaction.before count (stop.getD 1000))).toBaseIO
  match result, stop with
  | .ok (), none => pure ()
  | .error e, some _ =>
    unless e.toString == "injected failure" do throw e
  | _, _ => throw (IO.userError "unexpected retention commit")
  let expected := if stop.isSome then "before" else "after"
  unless (← IO.FS.readFile (root / parent / "source")) == expected &&
      (← IO.FS.readFile (root / child / "run.js")) == "retained" &&
      (← Runtime.Executables.readTarget (root / bin)) == "../q/run.js" &&
      (← root.readDir).size == 1 do throw (IO.userError "incomplete nested package or bin")
  count.get

def priorFlags : IO Unit := do
  let t ← treeAt "/project"
  let some q := t.node? child | throw (IO.userError "missing nested package")
  let flags := (t.flags.insert "" {optional := true}).insert parent {optional := true}
  let bad := {t with flags := flags.insert child {optional := true}}
  let set : Locations := .ofList ["",parent,child]
  let linked := {bad with nodes := bad.nodes.insert child {q with workspace := true}, appendState := none}
  let stale := {bad with nodes := bad.nodes.insert parent q, appendState := none}
  unless (Install.Retention.dropOnError bad {} "").isNone &&
      (Install.Retention.dropOnError bad set child).isNone &&
      (Install.Retention.dropOnError stale {} parent).isNone &&
      (Install.Retention.roots linked (.ofList [child])).isEmpty &&
      (Install.Retention.roots bad set).isEmpty &&
      (Install.Retention.roots t (.ofList [parent,child])).map (·.location) == [parent] do
    throw (IO.userError "unsafe failed dependency cleanup")

def run : IO Unit := do
  priorFlags
  let size ← attempt none
  unless size == 8 do throw (IO.userError s!"unexpected step count {size}")
  for i in [:size+1] do
    let _ ← attempt (some i)
  IO.println "Nested module and executable recovered across all nine publication cut points."

end Tests.Retention
