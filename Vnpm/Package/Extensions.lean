import Vnpm.Lockfile.Load
import Vnpm.Package.Name
import Vnpm.SemVer.RangeParse

namespace Vnpm.Package.Extensions

abbrev Error := Lockfile.Error

def normal := ["dependencies", "optionalDependencies"]
def fields := normal ++ ["peerDependencies", "peerDependenciesMeta"]

abbrev Entry := List Nat × String

def before (a b : Entry) : Bool := a.1 <= b.1

def sorted (entries : List Entry) : List Entry := entries.mergeSort before

def renderFields (entries : List Entry) : String :=
  "{" ++ String.intercalate "," ((sorted entries).map Prod.snd) ++ "}"

def canonical (j : Json) : String :=
  match j with
  | .obj pairs =>
    renderFields (pairs.map fun p => (Utf16.units p.1, Json.quote p.1 ++ ":" ++ canonical p.2))
  | .arr xs => "[" ++ String.intercalate "," (xs.map canonical) ++ "]"
  | scalar => scalar.render
termination_by sizeOf j
decreasing_by
  · rename_i hp
    have h := List.sizeOf_lt_of_mem hp
    cases p
    simp_all
    omega
  · decreasing_tactic

structure Rule where
  key : String
  name : String
  range : Option String
  ext : Json
  deriving Repr, BEq

structure Table where
  raw : Option Json := none
  rules : List Rule := []
  deriving Repr

def parseSelector (key : String) : Except Error (String × Option String) := do
  let invalid := fun msg => Lockfile.Error.mk "EEXTENSIONSELECTOR" msg
  if key.isEmpty then throw (invalid "Invalid packageExtensions selector: \"\"")
  let (initial, tail) := if key.startsWith "@" then ("@", (key.drop 1).toString) else ("", key)
  let parts := tail.splitOn "@"
  let name := initial ++ parts.headD ""
  let range := if parts.length == 1 then none else some (String.intercalate "@" parts.tail)
  if !Name.validOld name then
    throw (invalid s!"Invalid package name in packageExtensions selector: \"{key}\"")
  if let some text := range then
    if (SemVer.trim text).isEmpty then
      throw (invalid s!"Invalid packageExtensions selector: \"{key}\". Use the name only to match every version.")
    if (SemVer.Range.parse text true).isNone then
      throw (invalid (s!"Invalid version range in packageExtensions selector: \"{key}\". " ++
        "Selectors accept a package name with an optional semver range only."))
  return (name, range)

def object (j : Json) : Bool := j matches .obj _

def label (key : String) := "packageExtensions[\"" ++ key ++ "\"]"

def deletes (v : Json) := v == .null || v == .bool false || v == .str "-"

/-- For the public library Error object. The CLI projects to code/message. -/
structure Issue where
  cause : Error
  details : Json.Fields := []
  deriving Repr

def failure (key : String) (e : Error) (more : Json.Fields := []) : Issue :=
  ⟨e, ("selector",.str key) :: more⟩

def readKey (key : String) : Except Issue (String × Option String) :=
  (parseSelector key).mapError fun e => if key.isEmpty then ⟨e,[]⟩ else failure key e

def atField (field : String) (name : Option String := none) : Json.Fields :=
  ("field",.str field) :: name.toList.map (fun n => ("name",.str n))

def inspect (key : String) (ext : Json) : Except Issue Unit := do
  let title := label key
  let wrong := fun name => Lockfile.Error.mk "EEXTENSIONVALUE" (name ++ " must be an object")
  if !object ext then throw (failure key (wrong title))
  for (field, content) in ext.fields do
    if !fields.contains field then
      throw (failure key ⟨"EEXTENSIONFIELD", s!"{title} has unsupported field \"{field}\". Supported fields: " ++
        String.intercalate ", " fields ++ "."⟩ (atField field))
    if !object content then throw (failure key (wrong (title ++ "." ++ field)) (atField field))
  for field in normal ++ ["peerDependencies"] do
    for (name, val) in (ext.get field).fields do
      if deletes val then
        throw (failure key ⟨"EEXTENSIONDELETE",
          s!"{title}.{field}.{name} attempts deletion, which is not supported."⟩ (atField field name))
  for (name, metadata) in (ext.get "peerDependenciesMeta").fields do
    if !object metadata then
      throw (failure key (wrong (title ++ ".peerDependenciesMeta." ++ name))
        (atField "peerDependenciesMeta" name))

def validate (key : String) (ext : Json) : Except Error Unit :=
  (inspect key ext).mapError Issue.cause

def readRule (entry : String × Json) : Except Issue Rule := do
  let (name, range) ← readKey entry.1
  inspect entry.1 entry.2
  return ⟨entry.1, name, range, entry.2⟩

def readTable (raw : Option Json) : Except Issue Table := do
  let some input := raw | return {}
  if !object input then throw ⟨⟨"EEXTENSIONROOT", "packageExtensions must be an object"⟩,[]⟩
  let rules ← input.fields.mapM readRule
  return ⟨raw, rules⟩

def compile (raw : Option Json) : Except Error Table :=
  (readTable raw).mapError Issue.cause

def Rule.accepts (r : Rule) (name version : String) : Bool :=
  r.name == name && r.range.all fun raw =>
    (SemVer.Range.parse raw true).any (·.satisfies version)

def Table.hits (table : Table) (name version : String) :=
  table.rules.filter (·.accepts name version)

def Table.wouldMatch (table : Table) (name version : String) :=
  table.rules.any (·.accepts name version)

def Table.select (table : Table) (name version : String) : Except Error (Option Rule) := do
  match table.hits name version with
  | [] => return none
  | [r] => return some r
  | selected =>
    let keys := String.intercalate ", " (selected.map fun r => "\"" ++ r.key ++ "\"")
    throw ⟨"EEXTENSIONCONFLICT", s!"Multiple packageExtensions selectors match {name}@{version}: {keys}. " ++
      "Narrow or remove one of the overlapping rules."⟩

structure Applied where
  pkg : Json
  provenance : Option Json := none
  deriving Repr

def inherited (name : String) : Bool :=
  ["__proto__", "constructor", "hasOwnProperty", "isPrototypeOf", "propertyIsEnumerable", "toString",
   "toLocaleString", "valueOf", "__defineGetter__", "__defineSetter__", "__lookupGetter__", "__lookupSetter__"].contains name

def owns (pkg : Json) (field name : String) :=
  let obj := pkg.get field
  Update.truthy obj && ((obj.get? name).isSome || inherited name)

def existing (pkg : Json) (name : String) :=
  normal.find? (fun k => owns pkg k name)

def insertNormal (pkg : Json) (key field name : String) (spec : Json) : Except Issue Json := do
  if let some old := existing pkg name then
    throw (failure key ⟨"EEXTENSIONDUPDEP",
      s!"{label key}.{field}.{name} conflicts with the package's existing {old}.{name}. " ++
      "Use overrides to change a dependency version; packageExtensions only adds missing dependencies."⟩
      (atField field name ++ [("existingField",.str old)]))
  return pkg.set field ((pkg.get field).set name spec)

def overlay (prior data : Json) :=
  data.fields.foldl (fun obj p => obj.set p.1 p.2) (Json.obj (Update.entries prior))

def insertPeer (pkg : Json) (key field name : String) (value : Json) : Except Issue Json := do
  let properties := pkg.get field
  let newValue := if field == "peerDependenciesMeta" then
      Json.object (overlay (properties.get name) value).fields
    else value
  let next := pkg.set field (properties.set name newValue)
  if field == "peerDependenciesMeta" && !owns next "peerDependencies" name then
    throw (failure key ⟨"EEXTENSIONORPHANMETA", s!"{label key}.{field}.{name} " ++
      s!"has no corresponding peerDependencies.{name} after extension application."⟩ [("name",.str name)])
  return next

def applyRule (pkg : Json) (r : Rule) : Except Issue Applied := do
  let mut next := pkg
  let mut applied := Json.obj [("selector", .str r.key)]
  for field in fields do
    let some additions := r.ext.get? field | continue
    if !normal.contains field && !(Update.truthy (next.get field)) then
      next := next.set field (.obj [])
    let mut names := #[]
    for (name, value) in additions.fields do
      if normal.contains field then next ← insertNormal next r.key field name value
      else next ← insertPeer next r.key field name value
      names := names.push (.str name)
    if !names.isEmpty then
      next := next.set field (Json.object (next.get field).fields)
      applied := applied.set field (.arr names.toList)
  return ⟨next, some applied⟩

def extend (pkg : Json) (r : Rule) : Except Error Applied :=
  (applyRule pkg r).mapError Issue.cause

def Table.apply (table : Table) (pkg : Json) : Except Error Applied := do
  let name := pkg.text "name"
  if name.isEmpty then return ⟨pkg, none⟩
  let some rule ← table.select name (pkg.text "version" "undefined") | return ⟨pkg, none⟩
  extend pkg rule

end Vnpm.Package.Extensions
