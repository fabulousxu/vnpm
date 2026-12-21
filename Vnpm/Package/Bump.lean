import Vnpm.SemVer.Increment
import Vnpm.Package.Update

namespace Vnpm.Package.Bump

structure Change where
  current : String
  next : String
  deriving BEq, Repr

def currentVersion (pkg : Json) : Except String String := do
  if pkg == .null then throw "Cannot read properties of null (reading 'version')"
  let value := pkg.get "version"
  if !Update.truthy value then return "0.0.0"
  let .str current := value | throw "version.trim is not a function"
  return current

inductive Decision where
  | invalid
  | unchanged (version : String)
  | selected (change : Change)
  deriving BEq, Repr

def decideVersion (current requested id : String) (allowSame : Bool) (tag : Option String) :
    Decision := Id.run do
  let cleaned := SemVer.clean current
  let selected := if (SemVer.valid requested true).isSome then SemVer.clean requested true
    else if requested == "from-git" then tag
    else cleaned.bind fun v => SemVer.inc v requested true id
  let some next := selected | return .invalid
  if !allowSame && some next == cleaned then return .unchanged next
  return .selected ⟨current, next⟩

def choose (current requested id : String) (allowSame : Bool) (tag : Option String := none) :
    Except String Change :=
  match decideVersion current requested id allowSame tag with
  | .invalid => .error ("Invalid version: " ++ requested)
  | .unchanged _ => .error "Version not changed"
  | .selected change => .ok change

def fields (pairs : Json.Fields) (next : String) : Json.Fields :=
  Json.put "version" (.str next) (pairs.filter (·.1 != "_id"))

def manifest (pkg : Json) (next : String) : Json :=
  match pkg with
  | .obj pairs => .obj (fields pairs next)
  | v => v

/-- libnpmversion updates only the top level and the root package entry.
    No new entry is added to the packages object. -/
def lockfile (lock : Json) (next : String) : Json := Id.run do
  let changed := manifest lock next
  let .obj pkgs := lock.get "packages" | return changed
  let some (.obj root) := pkgs.lookup "" | return changed
  let entry := Json.obj (Json.put "version" (.str next) root)
  return .obj (Json.put "packages" (.obj (Json.put "" entry pkgs)) changed.fields)

def render (file : Document) (updated : Json) : String :=
  match updated with
  | .obj _ | .arr _ => (layout file.raw).render updated
  | _ => updated.render ++ "\n"

end Vnpm.Package.Bump
