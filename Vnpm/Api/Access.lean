import Vnpm.Api.Request
import Vnpm.Registry.Access

namespace Vnpm.Api.Access

open Registry Membership Request

/-- The fallback is attached only to the package-list operation and
    applies once to the named error code. -/
structure Call where
  primary : Plan
  fallback : Option (String × Plan) := none
  deriving Repr

def Call.json (c : Call) := Json.arr [c.primary.json, (c.fallback.map fun (code,next) =>
  Json.arr [.str code,next.json]).getD .null]

def source (arg : Json) : Except Error Package.Spec.Result := do
  let ctx : Package.Spec.Context := ⟨"/","/"⟩
  let parsed ← match arg with
    | .str s => pure (Package.Spec.parse ctx s)
    | .arr [.str name,.str rawSpec] => pure (Package.Spec.resolve ctx name rawSpec)
    | .arr [.bool false,.str name,.str raw] =>
      throw {code := "EINVALIDPACKAGENAME",
             message := s!"Invalid package name \"{name}\" of package \"{name}@{raw}\": name must be a string."}
    | .arr [.bool true,.str name,.str raw] =>
      match Package.Spec.request (some name) raw with
      | .error e => throw {code := e.code, message := e.message}
      | .ok _ => throw (typeError "spec.toLowerCase is not a function")
    | .null => throw (typeError "Cannot read properties of null (reading 'name')")
    | .arr [] => throw (typeError "Cannot read properties of undefined (reading 'indexOf')")
    | .bool false => throw (typeError "arg.indexOf is not a function")
    | _ => throw invalid
  match parsed with
  | .error e => throw {code := e.code, message := e.message}
  | .ok result => return result

def registry (arg : Json) : Except Error Package.Spec.Result := do
  let spec ← source arg
  if !spec.registry then throw {message := "must use package name only"}
  return spec

def teamName (arg : Json) : Except Error String :=
  match arg with
    | .str name => pure name
    | .null => throw (typeError "Cannot read properties of null (reading 'startsWith')")
    | .arr [] => throw (typeError "Cannot read properties of undefined (reading 'startsWith')")
    | .bool false => throw (typeError "scopeTeam.startsWith is not a function")
    | _ => throw invalid

def parseTeam (arg : Json) : Except Error Membership.Entity := do
  let raw ← teamName arg
  let e := Registry.Access.split raw
  segment e.org
  segment e.team
  return e

def getPackages (arg : Json) : Except Error Call := do
  let e ← parseTeam arg
  let query := fun path => ({path, options := 1} : Plan)
  return ⟨query (Registry.Access.packageListPath e), some ("E404",query (Registry.Access.personal e))⟩

def query (arg : Json) (resource : String) : Except Error Call := do
  let spec ← registry arg
  return ⟨{path := Registry.Access.packagePath spec.request resource,options := 1},none⟩

def named (arg : Json) : Except Error (Package.Spec.Result × String) := do
  let spec ← registry arg
  let some name := spec.request.name |
    throw {code := "EINVALIDPACKAGENAME",message := "Package permissions require a package name"}
  return (spec,name)

def mfaBody (arg : Json) : Except Error Json :=
  match arg with
    | .str "none" => pure (Registry.Access.Setting.mfa none).body
    | .str "publish" => pure (Registry.Access.Setting.mfa (some false)).body
    | .str "automation" => pure (Registry.Access.Setting.mfa (some true)).body
    | .str s | .arr [.str s] => throw {message := "Invalid mfa setting " ++ s}
    | .null => throw (typeError "Cannot convert a Symbol value to a string")
    | _ => throw invalid

def mfa (arg : Json) : Except Error (List (String × Value)) := do
  let body ← mfaBody arg
  return body.fields.map fun (k,v) => (k,Value.literal v)

def settingBody : Option Json → Except Error (List (String × Value))
  | some value => mfa value
  | none => pure [("access",Value.argument 1)]

def setting (arg : Json) (level : Option Json) : Except Error Call := do
  let (spec,_) ← named arg
  let body ← settingBody level
  let change : Plan := {
    path := Registry.Access.packagePath spec.request "access", options := 2
    method := some .post, spec := some spec.format, reply := .ignore, body }
  return ⟨change,none⟩

def permission (arg pkg : Json) (grant : Bool) : Except Error Call := do
  let (spec,name) ← named pkg
  let team ← parseTeam arg
  unless team.safe do throw {message := "team must be in format `scope:team`"}
  let change : Plan := {
    path := team.path ++ "/package", options := if grant then 3 else 2
    method := some (if grant then .put else .delete), reply := .ignore
    spec := some spec.format, scope := some (component team.org)
    body := [("package",Value.literal (.str name))] ++ if grant then [("permissions",Value.argument 2)] else [] }
  return ⟨change,none⟩

def operation : Json → Except Error Call
  | .arr [.str "getPackages",arg] => getPackages arg
  | .arr [.str "getCollaborators",pkg] => query pkg "collaborators"
  | .arr [.str "getVisibility",pkg] => query pkg "visibility"
  | .arr [.str "setAccess",pkg] => setting pkg none
  | .arr [.str "setMfa",pkg,level] => setting pkg (some level)
  | .arr [.str "setPermissions",team,pkg] => permission team pkg true
  | .arr [.str "removePermissions",team,pkg] => permission team pkg false
  | _ => .error invalid

def plan (data : Json) : Result := Call.json <$> operation data

end Vnpm.Api.Access
