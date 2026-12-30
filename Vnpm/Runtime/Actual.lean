import Vnpm.Archive.Tar
import Vnpm.Graph.Ancestors
import Vnpm.Runtime.ActualTransform
import Vnpm.Graph.Cached
import Vnpm.Graph.Actual
import Vnpm.Runtime.Virtual

namespace Vnpm.Runtime

open Graph Config

namespace Actual

def readManifest (dir : String) (invalid : String → IO Unit := fun _ => pure ()) : IO (Json × Option Graph.Error) := do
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
      | .error msg =>
        invalid raw
        return failure "EJSONPARSE" ("Invalid package.json: JSONParseError: " ++ msg)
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
  index : Map Node := {}
  nodes : Array Node := #[]

def Scan.add (s : Scan) (n : Node) : Scan :=
  ⟨s.index.insert n.location n, s.nodes.push n⟩

def scanAt (opts : Graph.Options) (loc : String) (s : Scan) : Nat → IO Scan
  | 0 => throw (IO.userError ("installed tree depth exceeded: " ++ loc))
  | depth + 1 => do
    if s.index.contains loc then return s
    let path := Path.absolute opts.root loc
    let .ok real ← (IO.FS.realPath path).toBaseIO |
      return s.add (Graph.Actual.observed opts loc loc (.obj []) (some (← brokenLink path)))
    let target := Path.relative opts.root real.toString
    let (pkg, err) ← if opts.global && target.isEmpty then pure (Json.obj [], none)
      else readManifest real.toString
    let n := Graph.Actual.observed opts loc target pkg err
    let mut next := s.add n
    if n.isLink then return ← scanAt opts target next depth
    for name in ← childNames path do
      next ← scanAt opts (Location.dependency loc name) next depth
    return next

/-- A linked package can have dependencies in an intermediate node_modules.
    Cache directory entries, but load only explicitly requested packages there. -/
def addAncestors (opts : Graph.Options) (input : Scan) : IO (Except Graph.Error Scan) := do
  let mut scan := input
  let mut cache : Map Locations := {}
  for i in [:200000] do
    let some n := scan.nodes[i]? | return .ok scan
    if n.isLink || n.dummy || n.isRoot then continue
    let node ← match (n.place opts scan.index).declare opts with
      | .ok node => pure node
      | .error e => return .error e
    let outstanding := node.deps.filter (fun d =>
      !scan.index.contains (Location.dependency n.location d.name))
    if outstanding.isEmpty then continue
    for path in Ancestors.directories opts.root n.realpath do
      if !cache.contains path then cache := cache.insert path (.ofList (← childNames path))
    for d in outstanding do
      let found := Ancestors.first (fun path => cache[path]?.any (·.contains d.name))
        opts.root n.realpath
      let some path := found | continue
      let loc := Path.relative opts.root path
      if !scan.index.contains loc then
        scan := scan.add { Node.create opts.root loc (.obj []) with dummy := true }
      if scan.index[loc]?.any (·.dummy) then
        scan ← scanAt opts (Location.dependency loc d.name) scan 512
  return .error ⟨"", "installed graph observation limit exceeded"⟩

/-- Hidden lock entries describe directory names and mtimes. Before
    using their archive identities for installation, also check the
    physical manifests. A failed observation falls back to a full scan. -/
def installedArchives (root : System.FilePath) (packages : Json) : IO Bool := do
  for (loc, info) in packages.fields do
    if !Graph.Actual.checkArchive info then continue
    let parts := loc.splitOn "/"
    if !parts.contains "node_modules" then continue
    if !Archive.safePath parts || parts.any (fun part => part.toLower == ".git") then return false
    let file := root / loc / "package.json"
    let .ok real ← (IO.FS.realPath file).toBaseIO | return false
    if real != file then return false
    let .ok stat ← file.symlinkMetadata.toBaseIO | return false
    if stat.type != .file then return false
    let .ok raw ← (IO.FS.readFile file).toBaseIO | return false
    let .ok pkg := ManifestJson.parseFile raw | return false
    if !Graph.Actual.matchesArchive (Workspaces.folderName loc) info pkg then return false
  return true

def scanTree (opts : Graph.Options) (packages : Json) (ignoreMissing := false) (installing := false) :
    IO (Except Graph.Error Tree) := do
  let mut scan ← scanAt opts "" {} 512
  let some root := scan.nodes[0]? | return .error ⟨"", "missing root"⟩
  let opts ← match ← graphMembers opts root.pkg with
    | .error e => return .error e
    | .ok value => pure value
  for (_, path) in opts.workspaces do
    scan ← scanAt opts (Path.relative opts.root path) scan 512
  let nodes ← match ← transform opts root.pkg scan.nodes with
    | .error e => return .error e
    | .ok values => pure values
  if let some changed := nodes then
    scan := changed.foldl Scan.add {}
  if ignoreMissing then return Graph.Actual.build opts scan.nodes.toList packages installing
  match ← addAncestors opts scan with
  | .error e => return .error e
  | .ok complete => return Graph.Actual.build opts complete.nodes.toList packages installing

end Actual

namespace Actual

def forDiff (tree : Tree) : Tree :=
  let ordered := tree.all.mergeSort (fun a b => scanRank a <= scanRank b)
  {tree with order := ordered.map (·.location), appendState := none}

def inventoryOrder (tree : Tree) : Tree :=
  {tree with order := (inventory tree.all).map (·.location), appendState := none}

end Actual

structure Actual.Observer where
  lock : Lockfile.State → IO Unit := fun _ => pure ()
  virtual : IO Unit := pure ()

def loadActual (opts : Graph.Options) (lockOptions : Lockfile.Options := {}) (force := false)
    (forDiff := false) (inventory := false) (bare := false)
    (ready : IO Unit := pure ()) (observe : Actual.Observer := {}) (ignoreMissing := false)
    (transplant := false) :
    IO (Except Graph.Error Tree) := do
  let .ok path ← (IO.FS.realPath opts.root).toBaseIO |
    return .error ⟨"ENOENT", s!"ENOENT: no such file or directory, lstat '{opts.root}'"⟩
  let opts := {opts with root := path.toString}
  let scan : Json → IO (Except Graph.Error Tree) := fun data => do
    let data := if forDiff then Graph.Actual.diffRecords opts data else data
    let tree ← Actual.scanTree opts data ignoreMissing (forDiff || transplant)
    return if inventory then tree.map Actual.inventoryOrder
      else if forDiff then tree.map Actual.forDiff else tree
  ready
  if bare || opts.global then return ← scan .null
  if Cached.allowed opts force then
    match ← loadLock opts.root opts.home {hidden := true} with
    | .error e => return .error e
    | .ok state =>
      observe.lock state
      let usable ← if state.loaded && (forDiff || transplant) then Actual.installedArchives path state.packages
        else pure state.loaded
      if usable then
        observe.virtual
        let (pkg, err) ← Actual.readManifest opts.root
        let root := Graph.Actual.observed opts "" "" pkg err
        match ← graphMembers opts root.pkg with
        | .error e => return .error e
        | .ok options => return Cached.build options state root (← linkManifests options state) transplant
  match ← loadLock opts.root opts.home lockOptions with
  | .error e => return .error e
  | .ok state => observe.lock state *> scan state.packages

end Vnpm.Runtime
