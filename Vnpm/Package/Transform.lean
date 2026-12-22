import Vnpm.Package.Extensions
import Vnpm.Data.Inspect

namespace Vnpm.Package.Transform

open Extensions

def point := "transformManifest"

def shape : Error := ⟨"ENPMEXTENSIONSHAPE", ".npm-extension must export a transformManifest function"⟩

def text (pkg : Json) (field : String) (fallback : String) :=
  ((pkg.get? field).map Inspect.asString).getD fallback

def id (pkg : Json) := text pkg "name" "undefined" ++ "@" ++ text pkg "version" "undefined"

def identity (pkg : Json) :=
  let part := fun key => if Update.truthy (pkg.get key) then Inspect.asString (pkg.get key) else ""
  if Update.truthy (pkg.get "_integrity") then part "_integrity"
  else part "_resolved" ++ ":" ++ part "name" ++ "@" ++ part "version"

inductive Response where
  | value (result : Json)
  | threw (message : String)
  | promise
  deriving Repr, BEq

def returned (pkg : Json) : Response → Except Error Json
  | .threw message => .error ⟨"ENPMEXTENSIONTHROW",
      s!".npm-extension transformManifest threw while processing {id pkg}: {message}"⟩
  | .promise => .error ⟨"ENPMEXTENSIONRETURN",
      ".npm-extension transformManifest must return a manifest synchronously, not a promise, for " ++ id pkg⟩
  | .value out =>
    if object out then .ok out
    else .error ⟨"ENPMEXTENSIONRETURN",
      ".npm-extension transformManifest must return a manifest object for " ++ id pkg⟩

/-- Compare JSON as values, ignoring object key order but preserving arrays. -/
def same (a b : Option Json) := a.map canonical == b.map canonical

def forbidden (pkg : Json) (pair : String × Json) :=
  !fields.contains pair.1 && !same (some pair.2) (pkg.get? pair.1)

def fieldError (pkg : Json) (key : String) : Error :=
  ⟨"ENPMEXTENSIONFIELD", s!".npm-extension transformManifest changed unsupported field \"{key}\" on {id pkg}; " ++
    "only " ++ String.intercalate ", " fields ++ " may change"⟩

def invalid (pkg : Json) (suffix : String) : Error :=
  ⟨"ENPMEXTENSIONVALUE", ".npm-extension transformManifest set " ++ suffix ++
    " to an invalid value on " ++ id pkg⟩

def validEntry (field : String) (entry : Json) :=
  if field == "peerDependenciesMeta" then object entry else entry.string?.isSome

def invalidField (out : Json) (field : String) : Option String := do
  let some value := out.get? field | none
  if !object value then return field
  let (name,_) ← value.fields.find? fun p => !validEntry field p.2
  return field ++ "." ++ name

def validate (pkg out : Json) : Except Error Unit :=
  match out.fields.find? (forbidden pkg) with
  | some (key,_) => .error (fieldError pkg key)
  | none =>
    match fields.findSome? (invalidField out) with
    | some suffix => .error (invalid pkg suffix)
    | none => .ok ()

def replaceField (out pkg : Json) (field : String) : Json :=
  match out.get? field with
  | none => pkg
  | some value => pkg.set field value

/-- The caller can only replace complete allowed maps. Omitting a field
    preserves the original even when the return is a fresh object. -/
def merge (pkg out : Json) : Json :=
  fields.foldl (replaceField out) pkg

def differences (keys : List String) (equal : String → Bool) : List String :=
  (keys.eraseDups.filter fun n => !equal n).mergeSort
    (fun x y => Utf16.units x <= Utf16.units y)

def affected (before after : Json) : List String :=
  let b := Update.entries before
  let a := Update.entries after
  differences ((b.map Prod.fst) ++ (a.map Prod.fst)) fun n => same (b.lookup n) (a.lookup n)

def summary (lookup : String → List String) : Json.Fields :=
  fields.filterMap fun field =>
    let names := lookup field
    if names.isEmpty then none else some (field, .arr (names.map Json.str))

def changes (pkg next : Json) : Json.Fields :=
  summary fun field => affected (pkg.get field) (next.get field)

def change (pkg out : Json) : Option Applied :=
  let next := merge pkg out
  let diff := changes pkg next
  if diff.isEmpty then none
  else some ⟨next,some (.obj (("extensionPoint",.str point) :: diff))⟩

def apply (pkg : Json) (response : Response) : Except Error (Option Applied) := do
  if !Update.truthy (pkg.get "name") then return none
  let out ← returned pkg response
  validate pkg out
  return change pkg out

/-- A positive or negative cache hit always has a validated origin with
    the same identity. The reference shares a whole effective manifest
    across such inputs, whose untransformed fields can differ on disk. -/
structure Memo where
  entries : Std.HashMap String (Option Applied)
  origin : ∀ key result, entries[key]? = some result →
    ∃ pkg response, identity pkg = key ∧ apply pkg response = .ok result

def Memo.empty : Memo := ⟨∅, by simp⟩

def Memo.record (memo : Memo) (pkg : Json) (response : Response) (memoize : Bool) :
    Except Error (Option Applied × Memo) :=
  match ok : apply pkg response with
  | .error err => .error err
  | .ok result =>
    if !memoize then .ok (result,memo)
    else .ok (result, ⟨memo.entries.insert (identity pkg) result, by
      intro key value hit
      rw [Std.HashMap.getElem?_insert] at hit
      split at hit
      · rename_i sameKey
        cases hit
        exact ⟨pkg,response,eq_of_beq sameKey,ok⟩
      · exact memo.origin key value hit⟩)

end Vnpm.Package.Transform
