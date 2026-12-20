import Vnpm.Graph.Cached
import Vnpm.Graph.Actual
import Vnpm.Runtime.Virtual

namespace Vnpm.Runtime

open Graph Config

namespace Actual

def readManifest (dir : String) : IO (Json × Option Graph.Error) := do
  let path := System.FilePath.mk dir / "package.json"
  let failure := fun code msg => (Json.obj [], some (⟨code, msg⟩ : Graph.Error))
  let openError := fun code why =>
    failure code s!"Could not read package.json: Error: {code}: {why}, open '{path}'"
  match ← path.metadata.toBaseIO with
  | .error (.noFileOrDirectory ..) => return openError "ENOENT" "no such file or directory"
  | .error (.inappropriateType ..) => return openError "ENOTDIR" "not a directory"
  | .error e => return failure "" e.toString
  | .ok stat =>
    if stat.type == .dir then
      return failure "EISDIR" "Could not read package.json: Error: EISDIR: illegal operation on a directory, read"
    if stat.type != .file then return failure "" "expected regular package.json"
    match ← (IO.FS.readFile path).toBaseIO with
    | .error e => return failure "" e.toString
    | .ok raw =>
      match Package.decode path.toString raw with
      | .error msg => return failure "EJSONPARSE" ("Invalid package.json: JSONParseError: " ++ msg)
      | .ok doc =>
        if !Package.Update.truthy doc.content then return failure "" "Can not normalize without content"
        match ← (normalizedPackage dir doc.content).toBaseIO with
        | .error e => return failure "" e.toString
        | .ok pkg => return (pkg, none)

def childNames (path : String) : IO (List String) := do
  let dir := System.FilePath.mk path / "node_modules"
  let .ok names ← (listNames dir).toBaseIO | return []
  let mut out := #[]
  for name in names do
    if name.startsWith "." then continue
    if name.startsWith "@" then
      let .ok children ← (listNames (dir / name)).toBaseIO | return []
      for child in children do
        if !child.startsWith "." then out := out.push (name ++ "/" ++ child)
    else out := out.push name
  return out.toList

def brokenLink (path : String) : IO Graph.Error := do
  let mut target := path
  -- Lean's realPath cannot expose the missing destination of a dangling link.
  if let .ok result ← (IO.Process.output {cmd := "/usr/bin/readlink", args := #["-n", "--", path]}).toBaseIO then
    if result.exitCode == 0 then
      target := Path.absolute (Path.parent path) result.stdout
      if target == path then return ⟨"ELOOP", s!"ELOOP: too many symbolic links encountered, stat '{path}'"⟩
  return ⟨"ENOENT", s!"ENOENT: no such file or directory, lstat '{target}'"⟩

structure Scan where
  visited : Locations := {}
  nodes : Array Node := #[]

def Scan.add (s : Scan) (n : Node) : Scan :=
  ⟨s.visited.insert n.location, s.nodes.push n⟩

def scanAt (opts : Graph.Options) (loc : String) (s : Scan) : Nat → IO Scan
  | 0 => throw (IO.userError ("installed tree depth exceeded: " ++ loc))
  | depth + 1 => do
    if s.visited.contains loc then return s
    let path := Path.absolute opts.root loc
    let .ok real ← (IO.FS.realPath path).toBaseIO |
      return s.add (Graph.Actual.observed opts loc loc (.obj []) (some (← brokenLink path)))
    let target := Path.relative opts.root real.toString
    let (pkg, err) ← if opts.global && loc.isEmpty then pure (Json.obj [], none)
      else readManifest real.toString
    let n := Graph.Actual.observed opts loc target pkg err
    let mut next := s.add n
    if n.isLink then return ← scanAt opts target next depth
    for name in ← childNames path do
      next ← scanAt opts (Location.dependency loc name) next depth
    return next

def scanTree (opts : Graph.Options) (packages : Json) : IO (Except Graph.Error Tree) := do
  let mut scan ← scanAt opts "" {} 512
  let some root := scan.nodes[0]? | return .error ⟨"", "missing root"⟩
  let opts ← match ← graphMembers opts root.pkg with
    | .error e => return .error e
    | .ok value => pure value
  for (_, path) in opts.workspaces do
    scan ← scanAt opts (Path.relative opts.root path) scan 512
  return Graph.Actual.build opts scan.nodes.toList packages

end Actual

def loadActual (opts : Graph.Options) (lockOptions : Lockfile.Options := {}) (force := false) :
    IO (Except Graph.Error Tree) := do
  let .ok path ← (IO.FS.realPath opts.root).toBaseIO |
    return .error ⟨"ENOENT", s!"ENOENT: no such file or directory, lstat '{opts.root}'"⟩
  let opts := {opts with root := path.toString}
  if opts.global then return ← Actual.scanTree opts .null
  if Cached.allowed opts force then
    match ← loadLock opts.root opts.home {hidden := true} with
    | .error e => return .error e
    | .ok state =>
      if state.loaded then
        let (pkg, err) ← Actual.readManifest opts.root
        let root := Graph.Actual.observed opts "" "" pkg err
        match ← graphMembers opts root.pkg with
        | .error e => return .error e
        | .ok options => return Cached.build options state root (← linkManifests options state)
  match ← loadLock opts.root opts.home lockOptions with
  | .error e => return .error e
  | .ok state => Actual.scanTree opts state.packages

end Vnpm.Runtime
