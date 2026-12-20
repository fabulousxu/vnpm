import Vnpm.Resolver.Candidate

namespace Vnpm.Resolver.Inflate

open Graph

def needed (state : Lockfile.State) : Bool :=
  let version := Lockfile.numericVersion (state.originalVersion.getD .null)
  let old := if version.exponent == 0 then decide (version.mantissa < 2) else decide (version < 2)
  state.ancient || (state.loaded && old)

def heading (state : Lockfile.State) :=
  if state.ancient then "ancient lockfile" else "old lockfile"

def announcement (state : Lockfile.State) : List (String × String) :=
  if state.ancient || state.options.requested.all (· ≥ Lockfile.defaultVersion) then
    [(heading state, "\nThe " ++ state.options.filename ++ " file was created with an old version of npm,\n" ++
      "so supplemental metadata must be fetched from the registry.\n\n" ++
      "This is a one-time fix-up, please be patient...\n")]
  else []

def wanted (n : Node) : String :=
  if !n.resolved.isEmpty && (n.version.isEmpty || n.resolved.startsWith "file:") then n.resolved
  else n.version

structure Result where
  tree : Tree
  warnings : List (String × String) := []

def run {m : Type → Type} [Monad m] (fetch : Candidate.Fetch m) (t : Tree)
    (state : Lockfile.State) : ExceptT Graph.Error m Result := do
  if !needed state then return {tree := t}
  let mut messages := announcement state
  let mut records := #[]
  for n in t.all do
    if n.isRoot || !n.location.startsWith "node_modules" then
      records := records.push n
      continue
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
      messages := messages ++ [(heading state, "Could not fetch metadata for " ++ n.name ++ "@" ++ id ++
        " " ++ e.message)]
      records := records.push n
  let tree ← ExceptT.mk (pure (Tree.build t.opts records.toList (.obj t.lock.toList)))
  return ⟨tree, messages⟩

end Vnpm.Resolver.Inflate
