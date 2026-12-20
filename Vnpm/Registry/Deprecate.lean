import Vnpm.Registry.Submit
import Vnpm.Package.Spec
import Vnpm.Package.Update
import Vnpm.Data.Object

namespace Vnpm.Registry.Deprecate

open Package

structure Selection where
  spec : Spec.Result
  range : Option SemVer.Range
  message : String

/-- The command checks a loose range, but semver.satisfies constructs
    a new range without loose mode and with prereleases enabled. -/
def select (spec : Spec.Result) (message : String) : Except String Selection :=
  let raw := if spec.request.rawSpec == "*" then "*" else spec.fetch?.getD "null"
  if (SemVer.Range.parse raw true).isNone then .error ("invalid version range: " ++ raw)
  else .ok ⟨spec, SemVer.Range.parse raw false true, message⟩

def matchesVersion (s : Selection) (version : String) :=
  s.range.any (·.satisfies version)

def mark (msg : String) (v : Json) : Except String Json :=
  match v with
  | .obj fields => .ok (.obj (Json.put "deprecated" (.str msg) fields))
  | .arr _ => .ok v
  | .null => .error "Cannot set properties of null (setting 'deprecated')"
  | _ =>
    let ty := match v with | .str _ => "string" | .num _ => "number" | _ => "boolean"
    .error ("Cannot create property 'deprecated' on " ++ ty ++ " '" ++ Inspect.asString v ++ "'")

def edit (s : Selection) (entry : String × Json) : Except String (String × Json) :=
  if matchesVersion s entry.1 then (mark s.message entry.2).map (entry.1,·) else .ok entry

def processed (s : Selection) (fields : Json.Fields) : List String :=
  ((fields.takeWhile (fun p => (edit s p).isOk)).map Prod.fst).filter (matchesVersion s)

def entries (pkg : Json) : Except String Json.Fields :=
  if pkg == .null then .error "Cannot read properties of null (reading 'versions')"
  else if pkg.get "versions" == .null then .error "Cannot convert undefined or null to object"
  else .ok (Update.entries (pkg.get "versions"))

def update (s : Selection) (pkg : Json) (fields : Json.Fields) : Except String Json :=
  (fields.mapM (edit s)).map fun values => pkg.set "versions" (.obj values)

def notice (s : Selection) (name version : String) : String :=
  let id := name ++ "@" ++ version
  if s.message.isEmpty then "undeprecating " ++ id
  else "deprecating " ++ id ++ " with message \"" ++ s.message ++ "\""

def request (dry : Bool) (versions : List String) (body : Json) : Option Submit.Change :=
  if dry || versions.isEmpty then none else some (Submit.json .put body)

end Vnpm.Registry.Deprecate
