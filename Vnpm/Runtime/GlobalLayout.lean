import Vnpm.Install.GlobalLayout
import Vnpm.Runtime.BinLinks

namespace Vnpm.Runtime.GlobalLayout

open CLI Config Graph System Install.GlobalLayout

/-- Arborist checks ancestors before their children. Only a read-only
    operation may follow a link for diagnostics. Stop at the link itself
    before the write checks in prepare. -/
private def missingAt (root : String) (links : Nat) : IO (Option String) := do
  let mut path := ""
  for part in Path.components root do
    path := path ++ "/" ++ part
    match ← Transaction.kind path with
    | none => return some path
    | some .dir => pure ()
    | some .symlink =>
      let remaining + 1 := links | return none
      match ← (IO.FS.realPath path).toBaseIO with
      | .ok actual => path := if actual.toString == "/" then "" else actual.toString
      | .error (.noFileOrDirectory ..) =>
        let target := Path.absolute (Path.parent path) (← Executables.readTarget path)
        return ← missingAt target remaining
      | .error _ => return none
    | _ => return none
  return none

/-- Use Arborist realpath.js's depth limit for a chain of dangling links. -/
def missingComponent (root : String) (readOnly : Bool) : IO (Option String) :=
  missingAt root (if readOnly then 2000 else 0)

def prepare (root : String) (create := true) : IO Unit := do
  let dir := Path.parent root
  unless dir != "/" && root == Path.absolute dir "lib" &&
      Install.BinLinks.safe (root.drop 1).toString do
    throw (IO.userError s!"Unsafe global install root: {root}")
  let _ ← Transaction.parents "/" ((root.drop 1).toString ++ "/node_modules")
  if create then IO.FS.createDirAll root
  Transaction.requireRoot root
  match ← Transaction.kind (FilePath.mk root / "node_modules") with
  | none | some .dir => pure ()
  | _ => throw (IO.userError "Refusing a non-directory global node_modules")

def conflict (cfg : Layers) (path : String) : Result :=
  let summary := "EEXIST: file already exists\nFile exists: " ++ path
  let detail := "Remove the existing file and try again, or run npm\nwith --force to overwrite files recklessly."
  let r := commandError cfg "EEXIST" ("path " ++ path ++ "\n" ++ summary ++ "\n" ++ detail)
  {r with stdout := if cfg.flag "json" then jsonError "EEXIST" summary detail else ""}

/-- Distinguish an installed link into this package from a foreign global
    executable. Never replace a directory even if force is enabled. -/
def available (root slot file : String) (force : Bool) : IO Bool := do
  let rel := Path.relative root file
  unless isBin rel do throw (IO.userError s!"Invalid global executable path: {file}")
  if !(← Transaction.parents root rel) then return true
  match ← Transaction.kind file with
  | none => return true
  | some .dir => return false
  | some .symlink => return mayWrite slot file true (some (← Executables.readTarget file)) force
  | some _ => return mayWrite slot file true none force

def conflicts (cfg : Layers) (t : Tree) (nodes : List Node) : IO (Option Result) := do
  if !t.opts.global then return none
  let base := Path.parent t.opts.root
  for n in nodes do
    if !n.globalTop then continue
    unless top base t n do throw (IO.userError ("Unexpected global slot: " ++ n.location))
    for (file, _) in Install.Command.binFiles t n do
      if !(← available base n.path file (cfg.flag "force")) then return some (conflict cfg file)
  return none

/-- Arborist builds ordinary nodes before checking the link group again.
    Test the first group's winning scripts in staging to avoid leaving a
    dangling executable if the second group would fail. -/
def overlap (cfg : Layers) (t : Tree) (nodes : List Node) (origin : Node → System.FilePath) :
    IO (Option Result) := do
  if !t.opts.global || cfg.flag "force" || !cfg.flag "bin-links" then return none
  let (links, regular) := (nodes.filter (·.globalTop)).partition (·.isLink)
  if links.isEmpty || regular.isEmpty then return none
  let requested := links.flatMap (fun n => (Package.bins n.pkg).map Prod.fst)
  let mut seen : Std.HashSet String := {}
  for n in Install.BinLinks.ordered t regular do
    for (key, file) in Package.bins n.pkg do
      if seen.contains key then continue
      seen := seen.insert key
      if !requested.contains key then continue
      if (← Transaction.parents (origin n) file) && (← Transaction.kind (origin n / file)).isSome then
        return some (conflict cfg (Path.absolute (Path.parent t.opts.root) ("bin/" ++ key)))
  return none

structure Scope where
  packages : Transaction.Session
  links : Transaction.Session
  claimed : IO.Ref (Std.HashSet String)
  sources : Graph.Map Transaction.Session := {}

def withSources (scope : Scope) (run : Scope → IO α) (reject : α → Bool) : List String → IO α
  | [] => run scope
  | path :: rest =>
    Transaction.withSession path (reject := reject) fun tx =>
      withSources {scope with sources := scope.sources.insert path tx} run reject rest

/-- All roots have separate on-device staging directories. Keep the outer
    sessions active while the innermost operation publishes its results. -/
def withScope (tx : Transaction.Session) (t : Tree) (nodes : List Node) (allowed : List String)
    (run : Scope → IO α) (reject : α → Bool := fun _ => false) : IO α := do
  let claimed ← IO.mkRef ({} : Std.HashSet String)
  if !t.opts.global then return ← run ⟨tx,tx,claimed,{}⟩
  let base := Path.parent t.opts.root
  unless tx.root.toString == t.opts.root && t.opts.root == Path.absolute base "lib" do
    throw (IO.userError "Unexpected global install directory")
  let mut needed := #[]
  for n in nodes do
    if !n.globalTop || !n.isLink || (Package.bins n.pkg).isEmpty then continue
    unless external base t n allowed do
      throw (IO.userError ("Unauthorized global executable source: " ++ n.realpath))
    needed := needed.push n.realpath
  Transaction.withSession base (reject := reject) fun links =>
    withSources ⟨tx,links,claimed,{}⟩ run reject needed.toList.eraseDups

def source (scope : Scope) (entry : Install.BinLinks.Entry) :
    IO (Transaction.Session × Install.BinLinks.Entry) := do
  let file := Path.absolute scope.links.root.toString entry.script
  -- Prefer the package directory for a linked script, even if the
  -- directory happens to reside inside the global prefix.
  for (root,tx) in scope.sources do
    if let some rel := relativeScript root file then return (tx,{entry with script := rel})
  let some rel := relativeScript scope.packages.root.toString file |
    throw (IO.userError s!"Unsafe bin source: {file}")
  return (scope.packages,{entry with script := rel})

def retire (scope : Scope) (actual : Tree) (n : Node) (shallow := false) : IO Unit := do
  if n.globalTop then
    let tx := scope.links
    unless top tx.root.toString actual n do throw (IO.userError ("Invalid global slot: " ++ n.location))
    for (sect,name) in manualPages n.pkg do
      let dir := "share/man/man" ++ sect
      tx.ensure dir
      let file := tx.root / dir / name
      if (← Transaction.kind file) != some .symlink then continue
      if owns n.path file.toString (← Executables.readTarget file) then
        tx.retire (dir ++ "/" ++ name)
  for (file, _) in Install.Command.binFiles actual n do
    let dir := Path.parent file
    let some base := Install.Command.binRoot actual n | continue
    if dir != base then throw (IO.userError "Invalid bin directory")
    let tx := if n.globalTop then scope.links else scope.packages
    let root := tx.root.toString
    if n.globalTop then
      -- Uninstall must not remove a user file or a command owned by
      -- another package just because the old manifest names that bin.
      if !(← available root n.path file false) then continue
      tx.ensure "bin"
    else if shallow then
      -- move-file retries a missing bin after creating its parent.
      -- Only a checked local dependency slot may supply this path.
      let parent := Path.relative root dir
      unless Install.BinLinks.safe parent &&
          (parent == "node_modules/.bin" || parent.endsWith "/node_modules/.bin") do
        throw (IO.userError "Unsafe executable directory")
      tx.ensure parent
    let rel := Path.relative root file
    if (← Transaction.parents tx.root rel) && (← Transaction.kind (tx.root / rel)) == some .dir then
      throw (IO.userError s!"Refusing to retire a directory as a bin: {rel}")
    tx.retire rel

def build (scope : Scope) (t : Tree) (nodes : List Node) : IO Unit := do
  if !t.opts.global then return ← Executables.build scope.packages t nodes scope.claimed
  let mask ← Extract.processMask
  let (winners,seen) := Install.BinLinks.batchPlan scope.links.root.toString t nodes (← scope.claimed.get)
  scope.claimed.set seen
  for row in winners do
    let (scripts,e) ← source scope row.entry
    Executables.createAt scope.links scripts e mask

end Vnpm.Runtime.GlobalLayout
