import Vnpm.Api.Protocol
import Vnpm.Package.Transform

namespace Vnpm.Api.ArbTransform
open Package Extensions

def context (name version : String) : Json :=
  .obj [("name",.str name),("version",.str version)]

def problem (pkg : Json) (cause : Lockfile.Error) (field : Option String := none) : Api.Error :=
  {message := cause.message, code := cause.code
   details := ("pkgid",.str (Transform.id pkg)) :: field.toList.map (fun v => ("field",.str v))}

def describe (out : Json) : List String := fields.filter fun f => (out.get? f).isSome

def invalidAt (out : Json) : Option String :=
  fields.find? (fun field => (Transform.invalidField out field).isSome)

/-- Values are represented by their JS type, not by a lossy JSON dump
    of the manifest. JS reports inequality for explicitly returned keys;
    the choice of fields and every structural check are made here. -/
def validate (pkg : Json) (changed : List String) (out : Json) : Except Api.Error (List String) := do
  if let some field := changed.find? (fun name => !fields.contains name) then
    throw (problem pkg (Transform.fieldError pkg field) field)
  if !object out || !(out.fields.all fun p => fields.contains p.1) then throw Api.invalid
  match Transform.validate pkg out with
  | .error e => throw (problem pkg e (invalidAt out))
  | .ok () => return describe out

def failure (pkg : Json) (r : Transform.Response) : Result :=
  match Transform.returned pkg r with
  | .error e => .error (problem pkg e)
  | .ok _ => .error Api.invalid

def plan : Json → Result
  | .arr [.str "point"] => .ok (.str Transform.point)
  | .arr [.str "promise",.str n,.str v] => failure (context n v) .promise
  | .arr [.str "exception",.str n,.str v,.str e] => failure (context n v) (.threw e)
  | .arr [.str "invalid",.str n,.str v] => failure (context n v) (.value .null)
  | .arr [.str "check",.str n,.str v,.arr names,out] => do
    let some keys := names.mapM Json.string? | throw Api.invalid
    return .arr ((← validate (context n v) keys out).map Json.str)
  | _ => .error Api.invalid

end Vnpm.Api.ArbTransform
