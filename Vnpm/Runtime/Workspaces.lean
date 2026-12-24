import Vnpm.Config.WorkspaceSelection
import Vnpm.Config.WorkspaceWalk
import Vnpm.Runtime.Manifest
import Vnpm.Runtime.WorkspaceError
import Vnpm.Package.Normalize
import Vnpm.Runtime.NodePath
import Vnpm.Runtime.PackageOrder
import Vnpm.Config.Workspaces

namespace Vnpm.Runtime

open Config Workspaces

private def walkDirs (path : System.FilePath) (relative : String) (states : List Pattern.Cursor) :
    Nat → IO (List String)
  | 0 => throw <| IO.userError s!"workspace search depth exceeded at {path}"
  | depth + 1 => do
    let mut matchesFound := []
    for entry in Pattern.enumerate states (← path.readDir).toList (·.fileName) do
      let plain := Pattern.visit states entry.fileName false
      if plain.isEmpty || !(← entry.path.isDir) then continue
      let next := if (← entry.path.symlinkMetadata).type == .symlink then
          Pattern.visit states entry.fileName true
        else plain
      let name := if relative.isEmpty then entry.fileName else relative ++ "/" ++ entry.fileName
      if Pattern.matched next then matchesFound := name :: matchesFound
      let more := Pattern.deeper next
      if !more.isEmpty then
        let subdirs ← walkDirs entry.path name more depth
        matchesFound := subdirs ++ matchesFound
    return matchesFound

/-- Enumerate all selected manifests, not just the one containing the cwd.
    A sibling with a conflicting name must also make discovery fail. -/
def workspaceMapWith (read : String → IO (Except String Json)) (root : String) (pkg : Json) : IO (Except WorkspaceError (List Member)) := do
  let rules ← match patterns pkg with
    | .error message => return .error (.config message)
    | .ok rules => pure rules
  if rules.positive.isEmpty then return .ok []
  let plan := rules.plan
  let dirs ← match ← (walkDirs root "" (Pattern.start plan.initial) 512).toBaseIO with
    | .ok dirs => pure dirs
    | .error err => return .error (.io err.toString)
  let dirs := if Pattern.acceptsDirectory plan.initial then "." :: dirs else dirs
  let ordered ← if dirs.any (Archive.PackageOrder.needed .workspace) then do
      match ← PackageOrder.order (← currentNode) .workspace dirs id with
      | .ok sorted => pure (plan.grouped sorted)
      | .error message => return .error (.io message)
    else pure (rules.order dirs)
  let mut found := []
  for name in ordered do
    let path := Path.systemAbsolute root name
    let manifest := Path.systemAbsolute path "package.json"
    if !(← isFile manifest) then
      if ← (System.FilePath.mk manifest).isDir then return .error (.directory path)
      continue
    match ← read path with
    | .ok content =>
      match Package.Normalize.requireContent content with
      | .error why => return .error (.invalidContent path why)
      | .ok data => found := member path data :: found
    | .error err => return .error (.invalidManifest path err)
  return (validate found.reverse).mapError WorkspaceError.duplicate

def workspaceMap (root : String) (pkg : Json) :=
  workspaceMapWith readPackage root pkg

def workspaceParent (cfg : Layers) (localDir : String) (files : List Marker) :
    IO (Except LoadFailure (Option String)) := do
  if !enabled cfg then return .ok none
  for marker in (files.dropWhile (·.path != localDir)).tail do
    if !marker.packageFile then continue
    let .ok pkg ← readPackage marker.path | continue
    let declaration := pkg.get "workspaces"
    if [.null, .bool false, .str "", .num 0].contains declaration then continue
    match ← workspaceMap marker.path pkg with
    | .error issue => return .error issue.startup
    | .ok members =>
      if let some root := promote localDir marker.path members then return .ok (some root)
  return .ok none

def selectMembers (request : Selection) (pkg : Json) :
    IO (Except WorkspaceError (List Member)) := do
  if let .error why := Package.Normalize.requireContent pkg then
    return .error (.invalidContent request.root why)
  match ← workspaceMap request.root pkg with
  | .error err => return .error err
  | .ok all => return (request.select (Key.root pkg) all).mapError .noneFound

end Vnpm.Runtime
