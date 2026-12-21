import Vnpm.Arborist.Save
import Vnpm.Runtime.Actual
import Vnpm.Runtime.SaveLock
import Vnpm.Runtime.TreeLog

namespace Vnpm.Runtime.TreeSave

open System Arborist Arborist.Save

structure Snapshot where
  state : Lockfile.State
  plan : List Save.Target
  project : Option String
  hidden : Option String
  yarn : Option String

private def prior (root : FilePath) (name : String) : IO (Option String) := do
  let raw ← Transaction.read? root name
  if raw.isSome then
    if (← (root / name).symlinkMetadata).numLinks != 1 then
      throw (IO.userError s!"Unsafe lockfile: {name}")
  return raw

/-- Record the bytes before reading the tree. Only explicit save requests
    may turn these observations into writes. Hidden locks require an existing
    node_modules directory, and a hidden read must not switch to a root save. -/
def capture (cmd : Command) (o : Options) (opts : Graph.Options) (lock : Lockfile.Options) :
    IO (Except Graph.Error (Option Snapshot)) := do
  if (cmd == .actual && opts.global) || (plan o cmd false).isEmpty then return .ok none
  let root := FilePath.mk opts.root
  Transaction.requireRoot root
  let cache ← if cmd == .actual && Graph.Cached.allowed opts (o.flag "forceActual") then
      match ← loadLock opts.root opts.home {hidden := true} with
      | .error e => return .error e
      | .ok s => pure (if s.loaded then some s else none)
    else pure none
  let useHidden := cache.isSome
  let files := plan o cmd useHidden
  let project ← if files.contains .project then prior root Save.Target.project.file else pure none
  let hidden ← if files.contains .hidden then prior root Save.Target.hidden.file else pure none
  let yarn ← if useHidden then pure none else prior root "yarn.lock"
  let state ← match cache with
    | some s => pure (.ok s)
    | none => loadLock opts.root opts.home lock
  return state.map fun s => some ⟨s, files, project, hidden, yarn⟩

private def writeYarn (root : FilePath) (snap : Snapshot) (tree : Graph.Tree) : IO Unit := do
  let some raw := snap.yarn | return
  if !snap.state.hasYarn then return
  match Lockfile.Yarn.fromTree tree with
  | .error e => throw (IO.userError e.message)
  | .ok table =>
    unless table.index.isEmpty do
      unless (← prior root "yarn.lock") == some raw do throw (IO.userError "Yarn lock changed")
      updateFile (root / "yarn.lock") raw table.render

def save (l : TreeLog.Listener) (cwd : String) (snap : Snapshot) (tree : Graph.Tree) : IO Unit := do
  let root := FilePath.mk tree.opts.root
  Transaction.requireRoot root
  let mut state := snap.state
  let mut hidden := snap.hidden
  for target in snap.plan do
    match rebuild tree state target with
    | .error err => throw (IO.userError err.message)
    | .ok result => state := result
    unless state.options.filename == target.file do throw (IO.userError "Invalid lock plan")
    if target == .hidden then
      unless ← Transaction.parents root target.file do continue
    let expected := if target == .hidden then hidden else snap.project
    unless (← prior root target.file) == expected do
      throw (IO.userError s!"Lockfile changed: {target.file}")
    let notes ← savePackageLock root.toString cwd state expected
    for note in notes do l.message .warn ("shrinkwrap " ++ note)
    if target == .hidden then hidden := some (Lockfile.stringify state)
  writeYarn root snap tree

end Vnpm.Runtime.TreeSave
