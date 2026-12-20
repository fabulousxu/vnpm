import Vnpm.Package.Update
import Vnpm.Package.Manifest
import Vnpm.Package.Hosted
import Vnpm.SemVer.Version
import Vnpm.Data.Inspect

namespace Vnpm.Package.Fix

open Update

def validName (name : String) : Bool :=
  let encoded := fun (s : String) =>
    s.toList.all (fun c => c.isAlphanum || "-_.!~*'()".contains c)
  let correct := match name.splitOn "/" with
    | [scope, base] => scope.startsWith "@" && scope.length > 1 && !base.isEmpty &&
      encoded (scope.drop 1).toString && encoded base
    | [_] => encoded name
    | _ => false
  correct && !name.startsWith "." && !["node_modules", "favicon.ico"].contains name.toLower

def fixName (value : Json) : Except String String := do
  if !truthy value then return ""
  let .str s := value | throw "name field must be a string."
  let name := SemVer.trim s
  if !validName name then throw ("Invalid name: " ++ Json.quote name)
  return name

def fixVersion (value : Json) : Except String String := do
  if !truthy value then return ""
  let failure := "Invalid version: \"" ++ Inspect.asString value ++ "\""
  let .str s := value | throw failure
  if (SemVer.valid s true).isNone then throw failure
  let some version := SemVer.clean s true | throw failure
  return version

def ident (data : Json) : String :=
  let display := fun v => if v == Json.null then "" else Inspect.asString v
  display (data.get "name") ++ "@" ++ display (data.get "version")

def fixBin (data : Json) : Json :=
  let values := bins data
  let normalized := if values.isEmpty then none else some (Json.object
    (values.map fun (k, v) => (k, .str v)))
  .obj (Query.assignObject data.fields "bin" normalized)

def bundle (data : Json) : Option Json :=
  match data.get? "bundleDependencies" with
  | some (.bool false) => some (.arr [])
  | some (.bool true) => some (.arr ((entries (data.get "dependencies")).map fun p => .str p.1))
  | some (.obj pairs) => some (.arr (pairs.map fun p => .str p.1))
  | some (.arr items) => some (.arr items)
  | _ => none

def script (command : String) : String :=
  let slash := command.replace "\\" "/"
  let start := if slash.startsWith "./" then 2 else 0
  let rest := (slash.drop start).toString
  if rest.startsWith "node_modules/" && (rest.drop 14).startsWith "bin/" then
    (command.drop (start + 18)).toString
  else command

def scripts? : Json → Option Json
  | .obj fields => some (.obj (fields.filterMap fun (key, value) =>
    value.string?.map fun s => (key, .str (script s))))
  | .arr xs => some (.arr (xs.map fun x => (x.string?.map fun s => Json.str (script s)).getD .null))
  | .null => some .null
  | _ => none

def repository (data : Json) : Option Json := Id.run do
  let repo := if truthy (data.get "repositories") then Query.property? (data.get "repositories") "0"
    else data.get? "repository"
  match repo with
  | some (.str url) =>
    if url.isEmpty then return repo
    return some (.obj [("type", .str "git"), ("url", .str (Hosted.normalize url true))])
  | some (.obj pairs) =>
    let some (.str url) := pairs.lookup "url" | return repo
    return some (.obj (Json.put "url" (.str (Hosted.normalize url true)) pairs))
  | _ => return repo

def depPair (s : String) : String × Json :=
  let full := SemVer.trim s
  let name := (full.takeWhile (fun c => !("@><=".contains c || SemVer.whitespace c))).toString
  let rest := (full.drop name.length).toString
  let name := if !rest.isEmpty then (name.dropSuffix ":").toString else name
  let spec := ((full.drop name.length).dropPrefix "@").toString
  (name, .str (SemVer.trim spec))

def dependencies? (optional : Bool) (raw : Json) : Option Json := Id.run do
  let atoms : Json := match raw with
    | .str text =>
      if text.isEmpty then raw else
        let words : List String := ((SemVer.trim text).split (fun (c : Char) => c == ',' || SemVer.whitespace c)).toStringList
        .arr ((words.filter (!·.isEmpty)).map Json.str)
    | _ => raw
  let data := match atoms with
    | .arr xs => Json.object (xs.filterMap (fun x => x.string?.map depPair))
    | _ => atoms
  if optional then return some data
  let .obj fields := data | return none
  return some (Json.obj (fields.filterMap fun (name, value) =>
    value.string?.map fun s => (name, .str (Hosted.normalize s))))

/-- Run after asynchronous bin checks, with the names and version before the
    remaining package-json transformations. Unrelated fields keep their positions. -/
def normalize (data : Json) (name version : String) : Json := Id.run do
  let mut fields := Json.put "name" (.str name) data.fields
  fields := Json.put "version" (.str version) fields
  fields := Query.assignObject fields "bundleDependencies" (bundle data)
  if let some value := data.get? "scripts" then
    fields := Query.assignObject fields "scripts" (scripts? value)
  fields := Query.assignObject fields "repository" (repository data)
  for key in ["dependencies", "devDependencies", "optionalDependencies"] do
    if let some value := data.get? key then
      fields := Query.assignObject fields key (dependencies? (key == "optionalDependencies") value)
  return Json.object fields

end Vnpm.Package.Fix
