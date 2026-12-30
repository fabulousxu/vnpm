import Vnpm.Package.GitRemote
import Vnpm.Config.Paths

namespace Vnpm.Package.GitModule

open GitRemote

inductive Origin
  | disk (boundary dir : String)
  | remote (u : Endpoint)
  deriving Repr, BEq

def clean (value : String) : Bool :=
  !value.isEmpty && !value.contains '\\' &&
    value.toList.all (fun c => c.toNat ≥ 32 && c.toNat != 127)

def supported (path : String) : Bool :=
  clean path && Archive.safePath (path.splitOn "/") &&
    !(path.splitOn "/").any (fun part => part.toLower == ".git")

def validDisk (boundary path : String) : Bool :=
  boundary.startsWith "/" && boundary != "/" && path.startsWith (boundary ++ "/") &&
    supported (path.drop 1).toString

def isRelative (url : String) := url.startsWith "./" || url.startsWith "../"

private def diskPath (dir url : String) : Option String := do
  let raw ← if url.startsWith "file:///" then GitSource.localRepo {fetch := some url, save := url, attrs := {}}
    else if isRelative url || (url.startsWith "/" && !url.startsWith "//") then some url else none
  return Config.Path.absolute dir raw

/-- A Git relative URL treats the containing repository as a directory.
    Remote gitlinks may not opt into local files or change the origin. -/
def remote (parent : Endpoint) (url : String) : Option Endpoint := do
  let raw := if isRelative url then
      let path := Config.Path.absolute ("/" ++ parent.path) url
      ({parent with path := (path.drop 1).toString} : Endpoint).url
    else url
  let child ← parseWith parent.transport.shell raw
  guard (parent.transport == child.transport && parent.authority == child.authority)
  return child

def resolve (parent : Origin) (url : String) : Option Origin := do
  guard (clean url)
  match parent with
  | .disk boundary dir =>
    let path ← diskPath dir url
    guard (validDisk boundary path)
    return .disk boundary path
  | .remote u => return .remote (← remote u url)

structure Setting where
  path : Option String := none
  url : Option String := none

abbrev Settings := Std.HashMap String Setting
abbrev Mapping := Std.HashMap String String

private def field (input : Settings) (record : String) : Except String Settings := do
  let [key, value] := record.splitOn "\n" | throw "Invalid submodule setting"
  unless key.startsWith "submodule." && clean value do throw "Unsupported submodule setting"
  let parts := (key.drop 10).toString.splitOn "."
  let name := String.intercalate "." parts.dropLast
  unless supported name do throw "Invalid submodule name"
  let prior := input[name]?.getD {}
  match parts.getLast? with
  | some "path" =>
    if prior.path.isSome || !supported value then throw "Invalid submodule path"
    return input.insert name {prior with path := some value}
  | some "url" =>
    if prior.url.isSome then throw "Duplicate submodule URL"
    return input.insert name {prior with url := some value}
  | some "update" =>
    if value != "checkout" then throw "Unsupported submodule update"
    return input
  | some "branch" | some "ignore" | some "shallow" | some "fetchrecursesubmodules" =>
    -- We always pin the exact gitlink. No branch tracking or update script.
    return input
  | _ => throw "Unsupported submodule option"

/-- Consume only the NUL-delimited output of config --no-includes --file -.
    The config blob is read from the same Git commit as the gitlink. -/
def mapping (data : String) : Except String Mapping := do
  unless data.endsWith "\x00" do throw "Missing or truncated .gitmodules"
  let inputs ← (data.splitOn "\x00").dropLast.foldlM field {}
  let mut out : Mapping := {}
  for (_, row) in inputs.toList do
    let some path := row.path | throw "Missing submodule path"
    let some url := row.url | throw "Missing submodule URL"
    if out.contains path then throw "Duplicate submodule path"
    out := out.insert path url
  return out

end Vnpm.Package.GitModule
