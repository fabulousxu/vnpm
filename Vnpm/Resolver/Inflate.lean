import Vnpm.Resolver.Progress
import Vnpm.Resolver.Candidate

namespace Vnpm.Resolver.Inflate

open Graph

def needed (state : Lockfile.State) : Bool :=
  let version := Lockfile.numericVersion (state.originalVersion.getD .null)
  let old := if version.exponent == 0 then decide (version.mantissa < 2) else decide (version < 2)
  state.ancient || (state.loaded && old)

def title (ancient : Bool) :=
  if ancient then "ancient lockfile" else "old lockfile"

def heading (state : Lockfile.State) := title state.ancient

def description (filename : String) :=
  "\nThe " ++ filename ++ " file was created with an old version of npm,\n" ++
    "so supplemental metadata must be fetched from the registry.\n\n" ++
    "This is a one-time fix-up, please be patient...\n"

def failureMessage (name id : String) := "Could not fetch metadata for " ++ name ++ "@" ++ id

def announcement (state : Lockfile.State) : List (String × String) :=
  if state.ancient || state.options.requested.all (· ≥ Lockfile.defaultVersion) then
    [(heading state, description state.options.filename)]
  else []

def wanted (n : Node) : String :=
  if !n.resolved.isEmpty && (n.version.isEmpty || n.resolved.startsWith "file:") then n.resolved
  else n.version

structure Result where
  tree : Tree
  warnings : List (String × String) := []

def run {m : Type → Type} [Monad m] (fetch : Candidate.Fetch m) (t : Tree)
    (state : Lockfile.State) (notify : Progress.Observer m := Progress.ignore) : ExceptT Graph.Error m Result := do
  if !needed state then return {tree := t}
  liftM (notify (.start .inflate))
  let mut messages := announcement state
  for (label, text) in messages do liftM (notify (.warning label text))
  let mut records := #[]
  for n in t.all do
    if n.isRoot || !n.location.startsWith "node_modules" then
      records := records.push n
      continue
    liftM (notify (.start (.metadata n.location)))
    let id := wanted n
    let ctx := ⟨Config.Path.parent n.path, t.opts.home⟩
    let spec ← ExceptT.mk (pure ((Package.Spec.resolve ctx n.name id).mapError fun e => ⟨e.code, e.message⟩))
    let result : Except Graph.Error Json ← liftM (fetch {
      spec, root := false, link := false, owner := n.location, full := false})
    match result with
    | .ok pkg =>
      let pkg := pkg.set "_id" (.str (pkg.text "name" ++ "@" ++ pkg.text "version"))
      records := records.push {n with pkg}
    | .error e =>
      let msg := failureMessage n.name id ++ " " ++ e.message
      messages := messages ++ [(heading state, msg)]
      liftM (notify (.warning (heading state) msg))
      records := records.push n
    liftM (notify (.stop (.metadata n.location)))
  let tree ← ExceptT.mk (pure (Tree.build t.opts records.toList (.obj t.lock.toList)))
  liftM (notify (.stop .inflate))
  return ⟨tree, messages⟩

end Vnpm.Resolver.Inflate
