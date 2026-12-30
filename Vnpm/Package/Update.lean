import Vnpm.Package.Format
import Vnpm.Package.Query
import Vnpm.Package.DependencyGroups
import Vnpm.Data.NameOrder

namespace Vnpm.Package.Update

open Query

def truthy : Json → Bool
  | .null | .bool false | .str "" => false
  | .num n => n.mantissa != 0
  | _ => true

def entries : Json → Json.Fields
  | .arr xs => xs.zipIdx.map fun (v, i) => (toString i, v)
  | .str s => s.toList.zipIdx.map fun (c, i) => (toString i, .str (String.singleton c))
  | v => v.fields

def depTypes := ["dependencies", "optionalDependencies", "devDependencies", "peerDependencies"]

def sorted (fields : Json.Fields) : Json.Fields :=
  Collate.sortBy fields Prod.fst

def dependencyNames (data : Json) : List String :=
  depTypes.flatMap fun group => (entries (data.get group)).map Prod.fst

private def update (fields : Json.Fields) (key : String) (value : Option Json) : Json.Fields :=
  Query.assignObject fields key value

def dependencies (data : Json) (order : Option NameOrder.Table) : Except Error Json.Fields := do
  let mut result := entries data
  let optional := entries (data.get "optionalDependencies")
  for key in depTypes do
    let groupValue := data.get key
    if !truthy groupValue then continue
    let some values := NameOrder.sortBy? order (entries groupValue) Prod.fst |
      throw ⟨"", "Incomplete dependency ordering"⟩
    let values := if key == "dependencies" then DependencyGroups.withoutOptional optional values
      else values
    result := update result key (if values.isEmpty then none else some (Json.object values))
  let prod := entries (data.get "dependencies")
  return DependencyGroups.restore prod (entries (data.get "peerDependencies")) result

def validateScripts (data : Json) : Except Error Unit :=
  if truthy data && !(entries data).all (fun (_, v) => v.string?.isSome) then
    .error ⟨"ESCRIPTSINVALID", "package.json scripts should be a key-value pair of strings."⟩
  else .ok ()

private def invalidWorkspaces : Error :=
  ⟨"EWORKSPACESINVALID", "workspaces should be an array of strings."⟩

def validateWorkspaces (data : Json) : Except Error Unit := do
  if !truthy data then return ()
  match data with
  | .arr xs =>
    if xs.isEmpty || !xs.all (·.string?.isSome) then throw invalidWorkspaces
  | .str _ => throw ⟨"", "newWorkspaces.some is not a function"⟩
  | _ => throw invalidWorkspaces

/-- scripts and dependency groups use Object.entries/Object.keys. Other
    arrays, including workspaces, are saved with their original length. -/
def fieldsForUpdate (draft : Draft) : Json :=
  match draft with
  | .obj fields => Json.object <| fields.map fun (k, v) =>
    match v with
    | .arr xs =>
      if k == "scripts" || depTypes.contains k then (k, (Draft.obj (Draft.present xs)).json)
      else (k, v.json)
    | _ => (k, v.json)
  | .arr xs => (Draft.obj (Draft.present xs)).json
  | .packed data => data

/-- Array.some skips absent indexes, but validates every assigned value
    including explicit nulls. The length check still uses the full array. -/
def validateWorkspaceDraft (draft : Draft) : Except Error Unit :=
  match draft.get? "workspaces" with
  | some (.arr xs) =>
    if xs.isEmpty || !xs.all (fun x => x.all fun v => v.json.string?.isSome) then
      .error invalidWorkspaces
    else .ok ()
  | some v => validateWorkspaces v.json
  | none => .ok ()

def normalize (draft : Draft) (order : Option NameOrder.Table := none) : Except Error Json := do
  let data := fieldsForUpdate draft
  let scripts := data.get "scripts"
  validateScripts scripts
  validateWorkspaceDraft draft
  let fields ← dependencies data order
  if truthy scripts then return Json.object (Json.put "scripts" (Json.object (entries scripts)) fields)
  return Json.object fields

inductive Operation where
  | set (json force : Bool)
  | delete
  deriving Repr, BEq

def Operation.usage (op : Operation) : Error :=
  let why := match op with
    | .set .. => "npm pkg set expects a key=value pair of args."
    | .delete => "npm pkg delete expects key args."
  ⟨"EUSAGE", why⟩

def change (data : Draft) (op : Operation) (argument : String) : Except Error Draft := do
  match op with
  | .delete =>
    if argument.isEmpty then throw op.usage
    data.edit argument none
  | .set json force =>
    let key :: parts := argument.splitOn "=" | throw op.usage
    let text := String.intercalate "=" parts
    if key.isEmpty || text.isEmpty then throw op.usage
    let value ← if json then
        match ManifestJson.parse text with
        | .error _ => throw ⟨"", JsonError.describe text false⟩
        | .ok v => pure v
      else pure (Json.str text)
    data.edit key (some value) force

/-- The last argument may introduce a dependency name. Collect names
    only after every change has succeeded. -/
def prepare (doc : Document) (op : Operation) (args : List String) : Except Error Draft :=
  if args.isEmpty then .error op.usage
  else args.foldlM (fun data arg => change data op arg) (.packed doc.content)

def finish (doc : Document) (order : Option NameOrder.Table) (edited : Except Error Draft) :
    Except Error (Option String) :=
  match edited with
  | .error err => .error err
  | .ok data => (normalize data order).map doc.write?

/-- All requested changes and the known package fields must validate before
    a document can be offered for writing. -/
def plan (doc : Document) (op : Operation) (args : List String)
    (order : Option NameOrder.Table := none) : Except Error (Option String) :=
  finish doc order (prepare doc op args)

end Vnpm.Package.Update
