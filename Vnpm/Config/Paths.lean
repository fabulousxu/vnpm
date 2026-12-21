import Vnpm.Config.Layers

namespace Vnpm.Config

/-! POSIX lexical resolution. No filesystem lookup, so missing targets and symlinks
    retain the spelling that node:path.resolve would produce. -/
namespace Path

def sections (path : String) : List String :=
  (path.split '/').toList.map String.Slice.copy

def push (stack : List String) (part : String) : List String :=
  if part == "" || part == "." then stack
  else if part == ".." then stack.tail
  else part :: stack

def components (path : String) : List String :=
  ((sections path).foldl push []).reverse

def absolute (cwd value : String) : String :=
  let full := if value.startsWith '/' then value else cwd ++ "/" ++ value
  "/" ++ String.intercalate "/" (components full)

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

def parent (path : String) : String := absolute path ".."

/-- The directories examined for local projects, nearest first. -/
def ancestors (cwd : String) : List String :=
  (components cwd).foldl (fun dirs name =>
    absolute (dirs.headD "/") name :: dirs) ["/"]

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

def Paths.modules (paths : Paths) (isGlobal : Bool) : String :=
  Path.absolute (paths.base isGlobal) (if isGlobal then "lib/node_modules" else "node_modules")

end Vnpm.Config
