import Vnpm.Data.Json
import Vnpm.Data.Utf16

namespace Vnpm.Package.Query

structure Error where
  code : String
  message : String
  deriving Repr, BEq

inductive Step where
  | key (name : String)
  | append
  deriving Repr, DecidableEq

/-- A leading nonempty bracket pair is a literal part of the top-level key.
    Elsewhere, brackets protect embedded dots and [] denotes an append. -/
def parse (input : String) : List Step := Id.run do
  let text := input.trimAscii.toString
  let first :: parts := text.splitOn "[" | return [.key ""]
  let mut path := []
  let mut plain := first
  for part in parts do
    let key :: tail := part.splitOn "]" | continue
    if tail.isEmpty || (!key.isEmpty && plain.isEmpty && path.isEmpty) then
      plain := plain ++ "[" ++ part
      continue
    if !plain.isEmpty then path := path ++ (plain.splitOn ".").map Step.key
    path := path ++ [if key.isEmpty then Step.append else Step.key key]
    plain := ((String.intercalate "]" tail).dropPrefix ".").toString
  if plain.isEmpty && !path.isEmpty then return path
  return path ++ (plain.splitOn ".").map Step.key

/-- Keep JavaScript undefined separate from an explicit JSON null. In array
    projections it is visible in text and omitted by JSON serialization. -/
abbrev Fields := List (String × Option Json)

def asJson (fields : Fields) : Json :=
  Json.object (fields.filterMap fun (key, value) => value.map (key, ·))

def property? (data : Json) (key : String) : Option Json := do
  match data with
  | .arr items =>
    if let some i := Json.index? key then items[i]?
    else if key == "length" then return .num (.fromInt items.length)
    else none
  | .str text =>
    if key == "length" then return .num (.fromInt (Utf16.units text).length)
    let i ← Json.index? key
    let unit ← (Utf16.units text)[i]?
    return .str (String.singleton (Char.ofNat unit))
  | _ => data.get? key

def emptyBracket : Error :=
  ⟨"EINVALIDSYNTAX", "Empty brackets are not valid syntax for retrieving values."⟩

/-- A missing property produces no object. Projecting an empty array produces
    a present but empty object, which matters to view's version grouping. -/
def readPath? (raw : String) (unwrap : Bool) (data : Json) (label : String) :
    List Step → Except Error (Option Fields)
  | [] =>
    let value := match data with
      | .arr xs => if unwrap && xs.length ≤ 1 then xs.head? else some data
      | _ => some data
    .ok (some [(raw, value)])
  | .append :: _ => .error emptyBracket
  | .key k :: rest => do
    if let .null := data then throw ⟨"", "Cannot convert undefined or null to object"⟩
    if let .arr items := data then
      if k.toInt?.isNone && !k.isEmpty then
        let fields ← items.zipIdx.mapM fun (value, i) => do
          if let .null := value then
            throw ⟨"", s!"Cannot read properties of null (reading '{k}')"⟩
          return (s!"{label}[{i}].{k}", property? value k)
        return some fields
    let some value := property? data k | return none
    readPath? raw unwrap value (label ++ k) rest

def readPath (raw : String) (unwrap : Bool) (data : Json) (label : String) (path : List Step) :
    Except Error Fields :=
  (readPath? raw unwrap data label path).map (·.getD [])

/-- Queryable.ALL applies to a single string query. An array of strings
    still treats each member, including the empty string, as a path. -/
def readOne (data : Json) (key : String) (unwrap := true) : Except Error (Option Fields) :=
  if key.isEmpty then .ok (some [("", some data)])
  else readPath? key unwrap data "" (parse key)

def merge (groups : List Fields) : Fields :=
  let fields := groups.flatten
  let names := (fields.map Prod.fst).eraseDups
  names.map fun key => (key, (fields.reverse.lookup key).join)

def read (data : Json) (keys : List String) (unwrap := false) : Except Error Fields := do
  if !(data matches .obj _ | .arr _) then
    throw ⟨"ENOQUERYABLEOBJ", "Queryable needs an object to query properties from."⟩
  let groups ← keys.mapM fun key => readPath key unwrap data "" (parse key)
  return merge groups

def forbidden (key : String) : Bool := ["__proto__", "constructor", "prototype"].contains key

def blocked : Step → Option String
  | .key k => if forbidden k then some k else none
  | .append => none

def Step.isIndex : Step → Bool
  | .append => true
  | .key name => name.trimAscii.isEmpty || name.trimAscii.toString.toInt?.isSome

def Step.asKey (data : Json) : Step → Except Error String
  | .append => match data with
    | .arr xs => .ok (toString xs.length)
    | _ => .error ⟨"ENOAPPEND", "Can't use append syntax in non-Array element"⟩
  | .key name =>
    let trimmed := name.trimAscii.toString
    if trimmed.isEmpty then .ok "0"
    else .ok ((trimmed.toInt?.map toString).getD name)

def assignObject (fields : Json.Fields) (key : String) (value : Option Json) : Json.Fields :=
  match value with
  | none => fields.filter (·.1 != key)
  | some v => Json.put key v fields

/-- A resource limit is an explicit error, never a truncated or partial result. -/
def assignArray (items : List Json) (key : String) (value : Option Json) :
    Except Error (List Json) := do
  match value with
  | none =>
    let pos := key.toInt?.getD 0
    let i := if pos < 0 then items.length - pos.natAbs else pos.toNat
    return items.eraseIdx i
  | some v =>
    let some i := Json.index? key | return items
    if i < items.length then return items.set i v
    if i - items.length > 1000000 then
      throw ⟨"ERANGE", "Sparse array exceeds vnpm's allocation limit"⟩
    return items ++ List.replicate (i - items.length) Json.null ++ [v]

def container (data : Json) (step : Step) (force : Bool) : Json :=
  match data with
  | .arr xs =>
    if force && !step.isIndex then .obj (xs.zipIdx.map fun (x, i) => (toString i, x))
    else data
  | .obj fields => if fields.isEmpty && step.isIndex then .arr [] else data
  | _ => if step.isIndex then .arr [] else .obj []

structure Slot where
  parent : Json
  key : String
  old : Json

def descend (raw : String) (value : Option Json) (force : Bool) (data : Json)
    (step : Step) (rest : List Step) : Except Error Slot := do
  let current := container data step force
  let key ← step.asKey current
  let old := (property? current key).getD .null
  if let first :: _ := rest then
    if !force && value.isSome then
      if !(old matches .null | .arr _ | .obj _) then
        throw ⟨"EOVERRIDEVALUE", s!"Property {key} already exists and is not an Array or Object."⟩
      if (old matches .arr _) && !first.isIndex then
        throw ⟨"ENOADDPROP", s!"Can't add property {raw} to an Array."⟩
  return ⟨current, key, old⟩

def Slot.assign (slot : Slot) (value : Option Json) : Except Error Json := do
  match slot.parent with
  | .arr items => return .arr (← assignArray items slot.key value)
  | parent => return Json.object (assignObject parent.fields slot.key value)

def writePath (raw : String) (value : Option Json) (force : Bool) (data : Json) :
    List Step → Except Error Json
  | [] => .ok data
  | step :: rest =>
    match blocked step with
    | some bad => .error ⟨"EFORBIDDENKEY", s!"Forbidden key: \"{bad}\""⟩
    | none =>
      match descend raw value force data step rest with
      | .error err => .error err
      | .ok slot =>
        match rest with
        | [] => slot.assign value
        | first :: tail =>
          match writePath raw value force slot.old (first :: tail) with
          | .error err => .error err
          | .ok next => slot.assign (some next)

def write (data : Json) (raw : String) (value : Option Json) (force := false) :
    Except Error Json :=
  if !(data matches .obj _ | .arr _) then
    .error ⟨"ENOQUERYABLEOBJ", "Queryable needs an object to query properties from."⟩
  else
    match writePath raw value force data (parse raw) with
    | .error err => .error err
    | .ok result =>
      -- Queryable mutates its root in place. A replacement container at the
      -- root is local to the recursive setter and cannot change its identity.
      .ok (match data, result with
        | .arr _, .obj _ | .obj _, .arr _ => data
        | _, _ => result)

end Vnpm.Package.Query
