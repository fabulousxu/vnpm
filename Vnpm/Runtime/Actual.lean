import Vnpm.Graph.Ancestors
import Vnpm.Runtime.Extension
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
    let (pkg, err) ← if opts.global && loc.isEmpty then pure (Json.obj [], none)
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

def scanTree (opts : Graph.Options) (packages : Json) : IO (Except Graph.Error Tree) := do
  let mut scan ← scanAt opts "" {} 512
  let some root := scan.nodes[0]? | return .error ⟨"", "missing root"⟩
  let opts ← match ← graphMembers opts root.pkg with
    | .error e => return .error e
    | .ok value => pure value
  for (_, path) in opts.workspaces do
    scan ← scanAt opts (Path.relative opts.root path) scan 512
  if let .error e ← Extension.check opts.root opts.extension then return .error e
  match ← addAncestors opts scan with
  | .error e => return .error e
  | .ok complete => return Graph.Actual.build opts complete.nodes.toList packages

end Actual

namespace Actual

/-- Simultaneously requested children are attached when their metadata
    completes. A failed lstat needs no manifest read. An additional parent
    lookup delays scoped packages and a readlink delays successful links.
    Model the single-libuv-worker order for disk-based diff traversal only.
    Hidden lockfile traversal already has its own order. -/
def scanRank (n : Node) : Nat :=
  if n.isRoot then 0
  else if n.error.any (fun e => e.code == "ENOENT" && e.message.contains "lstat") then 1
  else if n.error.any (·.code == "ENOENT") then 2
  else (if n.isLink then 5 else 3) + (if n.name.startsWith "@" then 1 else 0)

def forDiff (tree : Tree) : Tree :=
  let ordered := tree.all.mergeSort (fun a b => scanRank a <= scanRank b)
  {tree with order := ordered.map (·.location)}

/-- loadFSTree waits for all children of a package before descending
    into their node_modules. Preserve the order within each class of
    sibling reads when using one libuv worker. Hidden locks supply their
    own inventory order and do not use this disk traversal. -/
def inventoryOrder (tree : Tree) : Tree :=
  let targets := (tree.all.filterMap (·.link)).foldl (fun (s : Locations) k => s.insert k) {}
  let rank := fun (n : Node) =>
    let depth := if n.isRoot then 0 else max 1 ((n.location.splitOn "node_modules/").length - 1)
    (depth, if targets.contains n.location then 5 else scanRank n)
  let ranked := tree.all.map (fun n => (rank n,n.location))
  let ordered := ranked.mergeSort fun ((a,i),_) ((b,j),_) => a < b || (a == b && i <= j)
  {tree with order := ordered.map Prod.snd}

end Actual

def loadActual (opts : Graph.Options) (lockOptions : Lockfile.Options := {}) (force := false)
    (forDiff := false) (inventory := false) :
    IO (Except Graph.Error Tree) := do
  let .ok path ← (IO.FS.realPath opts.root).toBaseIO |
    return .error ⟨"ENOENT", s!"ENOENT: no such file or directory, lstat '{opts.root}'"⟩
  let opts := {opts with root := path.toString}
  let scan : Json → IO (Except Graph.Error Tree) := fun data => do
    let tree ← Actual.scanTree opts data
    return if inventory then tree.map Actual.inventoryOrder
      else if forDiff then tree.map Actual.forDiff else tree
  if opts.global then return ← scan .null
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
  | .ok state => scan state.packages

end Vnpm.Runtime
