import Vnpm.Config.Layers
import Vnpm.Config.WinPath

namespace Vnpm.Config

/-! POSIX lexical resolution. No filesystem lookup, so missing targets and symlinks
    retain the spelling that node:path.resolve would produce. -/
namespace Path

def sections (path : String) : List String :=
  (path.split '/').toList.map String.Slice.copy

def components (path : String) : List String :=
  ((sections path).foldl push []).reverse

def absolute (cwd value : String) : String :=
  let full := if value.startsWith '/' then value else cwd ++ "/" ++ value
  "/" ++ String.intercalate "/" (components full)

def staged (dest base : String) : String :=
  let combined := if dest.isEmpty then base else dest ++ "/" ++ base
  let rooted := combined.startsWith '/'
  let parts := ((sections combined).foldl (stagePush rooted) []).reverse
  let path := (if rooted then "/" else "") ++ String.intercalate "/" parts
  let path := if path.isEmpty then "." else path
  if combined.endsWith '/' && path != "/" then path ++ "/" else path

/-- Config.platform selects the home marker. The host resolves the path.
    A relative HOME uses the actual working directory. -/
def resolveField (cwd home value : String) (windows : Bool) : String :=
  if !home.isEmpty && (value.startsWith "~/" || (windows && value.startsWith "~\\")) then
    absolute (absolute cwd home) (value.drop 2).toString
  else absolute cwd value

def resolveHome (cwd home value : String) : String :=
  if value.startsWith "~/" && !home.isEmpty then absolute home (value.drop 2).toString
  else absolute cwd value

def relativeParts : List String → List String → List String
  | [], ys => ys
  | xs, [] => List.replicate xs.length ".."
  | x :: xs, y :: ys =>
    if x == y then relativeParts xs ys
    else List.replicate (xs.length + 1) ".." ++ (y :: ys)

def relative (base target : String) : String :=
  String.intercalate "/" (relativeParts (components base) (components target))

/-- Node's POSIX dirname drops trailing separators and a single final
component. Preserve all earlier spelling, including dots and the double root. -/
def dirname (path : String) : String :=
  let trimmed := path.toList.reverse.dropWhile (· == '/')
  match trimmed.dropWhile (· != '/') with
  | [] => if path.startsWith "/" then "/" else "."
  | [_] => "/"
  | [_, '/'] => "//"
  | _ :: rest => String.ofList rest.reverse

def parent (path : String) : String := absolute path ".."

/-- The directories examined for local projects, nearest first. -/
def ancestors (cwd : String) : List String :=
  (components cwd).foldl (fun dirs name =>
    absolute (dirs.headD "/") name :: dirs) ["/"]

/-- Host-specific configuration paths. Paths recorded in package
    manifests and registry names keep their own portable grammar. -/
def resolveOn (windows : Bool) (base value : String) : String :=
  if windows then WinPath.absolute base value else absolute base value

def systemAbsolute := resolveOn System.Platform.isWindows

def systemParent (path : String) : String :=
  if System.Platform.isWindows then WinPath.parent path else dirname path

def systemAncestors (path : String) : List String :=
  if System.Platform.isWindows then WinPath.ancestors path else ancestors path

end Path

structure Marker where
  path : String
  packageFile : Bool
  modulesDir : Bool
  deriving BEq, Repr

def Marker.isProject (m : Marker) : Bool := m.packageFile || m.modulesDir

def localBase (cwd : String) (explicitPath : Option String) (markers : List Marker) : String :=
  match explicitPath with
  | some dir => dir
  | none => ((markers.find? Marker.isProject).map Marker.path).getD cwd

structure Paths where
  localPrefix : String
  globalPrefix : String
  deriving Repr, BEq

def Paths.base (paths : Paths) (isGlobal : Bool) : String :=
  if isGlobal then paths.globalPrefix else paths.localPrefix

def Paths.modulesFor (paths : Paths) (windows isGlobal : Bool) : String :=
  Path.resolveOn windows (paths.base isGlobal)
    (if isGlobal && !windows then "lib/node_modules" else "node_modules")

def Paths.modules (paths : Paths) (isGlobal : Bool) : String :=
  paths.modulesFor System.Platform.isWindows isGlobal

/-- npm.globalBin is the prefix itself on Windows. Local binaries
    always live in the project's node_modules/.bin. -/
def Paths.binFor (paths : Paths) (windows isGlobal : Bool) : String :=
  if isGlobal then
    if windows then paths.globalPrefix else Path.absolute paths.globalPrefix "bin"
  else Path.resolveOn windows (paths.modulesFor windows false) ".bin"

end Vnpm.Config
