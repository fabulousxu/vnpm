import Vnpm.Resolver.Progress
import Vnpm.Graph.Virtual
import Vnpm.Integrity.Recorded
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

/-- For a registry alias the converted package name, rather than
    the installation slot, is the name used for metadata requests. -/
def requestName (n : Node) : String :=
  if !n.isLink && !n.packageName.isEmpty && (n.resolved.isEmpty ||
      n.resolved.startsWith "https://" || n.resolved.startsWith "http://") then n.packageName
  else n.name

/-- As in RegistryFetcher.manifest, additional algorithms are usable
    only when the recorded and reported digests are compatible. A
    rejected supplement cannot contribute edges to the rebuilt tree. -/
def validate (n : Node) (request : Package.Spec.Request) (pkg : Json) : Except Graph.Error Unit :=
  if request.name != some (pkg.text "name") then
    .error ⟨"EINVALIDPACKAGENAME","Package name does not match " ++ request.name.getD ""⟩
  else if n.integrity.isEmpty then .ok ()
  else
    let recorded := Integrity.parse n.integrity
    if recorded.isEmpty then .error ⟨Integrity.invalid.code,Integrity.invalid.message⟩
    else (Integrity.compatible recorded (Integrity.parse (pkg.text "_integrity"))).mapError
      fun e => ⟨e.code,e.message⟩

def supplement (n : Node) (spec : Package.Spec.Result) (pkg : Json) : Except Graph.Error Node :=
  let check := match spec.registryTarget? with
    | some (request, _) => validate n request pkg
    | none => .ok ()
  match check with
  | .error e => .error e
  | .ok _ =>
    let next := pkg.set "_id" (.str (pkg.text "name" ++ "@" ++ pkg.text "version"))
    .ok {n with pkg := next}

def recover (n : Node) (spec : Package.Spec.Result) (result : Except Graph.Error Json) :
    Node × Option Graph.Error :=
  match result.bind (supplement n spec) with
  | .ok updated => (updated, none)
  | .error e => (n, some e)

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
    let ctx : Package.Spec.Context := ⟨Config.Path.parent n.path, t.opts.home⟩
    let name := requestName n
    let id := wanted n
    let spec ← ExceptT.mk (pure ((Package.Spec.resolve ctx name id).mapError fun e => ⟨e.code, e.message⟩))
    let result : Except Graph.Error Json ← liftM (fetch {
      spec, root := false, link := false, owner := n.location, full := false})
    let (next,problem) := recover n spec result
    records := records.push next
    if let some e := problem then
      let separator := if e.code == "EINTEGRITY" then " Error: " else " "
      let msg := failureMessage name id ++ separator ++ e.message
      messages := messages ++ [(heading state, msg)]
      liftM (notify (.warning (heading state) msg))
    liftM (notify (.stop (.metadata n.location)))
  let tree ← ExceptT.mk (pure (Tree.build t.opts records.toList (.obj t.lock.toList)))
  liftM (notify (.stop .inflate))
  return ⟨tree, messages⟩

end Vnpm.Resolver.Inflate
