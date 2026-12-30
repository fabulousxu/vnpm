import Vnpm.Data.Json
import Vnpm.Config.Paths
import Vnpm.Config.Umask
import Vnpm.Config.Ini
import Vnpm.Data.Space
import Vnpm.Data.Lower

namespace Vnpm.Config

abbrev Environment := List (String × String)

structure Context where
  cwd : String
  home : String
  appRoot : String
  nodeExe : String
  env : Environment
  localAddresses : List String := []
  deriving Inhabited

inductive PrefixSource where
  | env | parent | grandparent | dest
  deriving Repr, BEq, DecidableEq

/-- Shared with the workspace API's loadGlobalPrefix plan. -/
def PrefixSource.choose (supplied windows staged : Bool) : PrefixSource :=
  if supplied then .env else if windows then .parent else if staged then .dest else .grandparent

def Context.rawPrefix (ctx : Context) (windows : Bool) : String :=
  let supplied := (ctx.env.lookup "PREFIX").getD ""
  let dest := (ctx.env.lookup "DESTDIR").getD ""
  let parent := Path.dirname ctx.nodeExe
  match PrefixSource.choose (!supplied.isEmpty) windows (!dest.isEmpty) with
  | .env => supplied
  | .parent => parent
  | .grandparent => Path.dirname parent
  | .dest => Path.staged dest (Path.dirname parent)

namespace Interpolation

/-- Read the source once. Neither the CLI nor JS parses the result of a
    replacement as another variable, even when it ends in backslashes. -/
inductive Part where
  | text (s : String)
  | field (name fallback : String) (escaped : Option String)
  deriving Inhabited, Repr, BEq

def reference (name : String) (optional : Bool) (slashes : Nat) : Part :=
  let literal := "${" ++ name ++ (if optional then "?" else "") ++ "}"
  .field name (if optional then "" else literal) (if slashes % 2 == 1 then some literal else none)

/-- npm names may contain whitespace and punctuation, except for the
    four grammar characters. A question mark is a suffix only. -/
def allowed (c : Char) : Bool := c != '$' && c != '{' && c != '?' && c != '}'

structure Field where
  name : List Char
  optional : Bool
  rest : List Char
  deriving Repr, BEq

def readField (body : List Char) : Option Field :=
  let name := body.takeWhile allowed
  if name.isEmpty then none
  else match body.dropWhile allowed with
    | '}' :: tail => some ⟨name,false,tail⟩
    | '?' :: '}' :: tail => some ⟨name,true,tail⟩
    | _ => none

theorem read_shorter {body : List Char} {field : Field}
    (parsed : readField body = some field) : field.rest.length < body.length := by
  have len := congrArg List.length (List.takeWhile_append_dropWhile (l := body) (p := allowed))
  rw [List.length_append] at len
  simp only [readField] at parsed
  split at parsed
  · contradiction
  · split at parsed <;> try contradiction
    all_goals
      rename_i tail eq
      cases parsed
      rw [eq] at len
      simp only [List.length_cons] at len
      dsimp only
      omega

/-- The pending literal is reversed. Only the trailing backslashes
    immediately before a valid opening are paired off. -/
def emit (rev : List Char) (field : Field) (out : Array Part) : Array Part :=
  let n := (rev.takeWhile (· == '\\')).length
  let literal := String.ofList (rev.drop ((n + 1) / 2)).reverse
  (out.push (.text literal)).push (reference (String.ofList field.name) field.optional n)

/-- A rejected opening is emitted verbatim. Resume immediately after
    the opening so that a later, nested reference is still recognized. -/
def scan (input rev : List Char) (out : Array Part) : Array Part :=
  match input with
  | [] => out.push (.text (String.ofList rev.reverse))
  | c :: rest =>
    if c == '$' && rest.head? == some '{' then
      match _h : readField rest.tail with
      | some field => scan field.rest [] (emit rev field out)
      | none => scan rest.tail [] (out.push (.text (String.ofList rev.reverse ++ "${")))
    else scan rest (c :: rev) out
termination_by input.length
decreasing_by
  all_goals simp only [List.length_cons, List.length_tail]
  all_goals first | omega | have := read_shorter _h; rw [List.length_tail] at this; omega

def split (value : String) : Array Part :=
  if value.contains '$' then scan value.toList [] #[] else #[.text value]

def expand (env : Environment) : Part → String
  | .text text => text
  | .field key fallback escaped => escaped.getD ((env.lookup key).getD fallback)

/-- Windows paths use the first environment entry matching modulo ASCII
    case. Keep non-ASCII characters and the spelling of unresolved names. -/
def windowsLookup (env : Environment) (name : String) : Option String :=
  let key := name.toLower
  (env.find? (fun pair => pair.1.toLower == key)).map Prod.snd

def expandWindows (env : Environment) : Part → String
  | .field key fallback none => (windowsLookup env key).getD fallback
  | part => expand env part

end Interpolation

def interpolate (env : Environment) (value : String) : String :=
  (Interpolation.split value).foldl (fun out p => out ++ Interpolation.expand env p) ""

def Context.pathField (ctx : Context) (windows : Bool) (trimmed : String) : String :=
  Path.resolveField ctx.cwd ctx.home (interpolate ctx.env trimmed) windows

/-- loadDefaults subjects even an environment-provided prefix to parseField. -/
def Context.prefixFor (ctx : Context) (windows : Bool) : String :=
  ctx.pathField windows (JS.trim (ctx.rawPrefix windows))

def Context.windowsField (ctx : Context) (trimmed : String) : String :=
  let value := (Interpolation.split trimmed).foldl
    (fun out p => out ++ Interpolation.expandWindows ctx.env p) ""
  WinPath.resolveField ctx.cwd ctx.home ctx.env value

def Context.windowsPrefix (ctx : Context) : String :=
  let supplied := (Interpolation.windowsLookup ctx.env "PREFIX").getD ""
  let raw := if supplied.isEmpty then WinPath.parent ctx.nodeExe else supplied
  ctx.windowsField (JS.trim raw)

def Context.defaultPrefix (ctx : Context) : String :=
  if System.Platform.isWindows then ctx.windowsPrefix else ctx.prefixFor false

/-- The first underscore is significant. Names scoped to a registry keep
    their original case and separators. -/
def importName (key : String) : String :=
  if key.startsWith "//" then key
  else JS.lower ((key.take 1).copy ++ (key.drop 1).copy.replace "_" "-")

def envKey? (raw : String) : Option String := do
  guard (raw.toLower.startsWith "npm_config_")
  return importName (raw.drop 11).copy

def field (ctx : Context) (key : String) (raw : Value) : Value := Id.run do
  let .text input := raw | return raw
  let value := JS.trim input
  let kind := kinds.lookup key
  if kind.any Kind.boolean && kind != some .browser && value.isEmpty then return .flag true
  if key != "replace-registry-host" && !(kind.any fun k => [.text, .nullableText, .path, .nullablePath, .strings,
      .nullableStrings, .number, .nullableNumber, .browser].contains k) then
    match value with
    | "true" => return .flag true
    | "false" => return .flag false
    | "null" => return .null
    | "undefined" => return .undefined
    | _ => pure ()
  if kind == some .path || kind == some .nullablePath then
    return .text (if System.Platform.isWindows then ctx.windowsField value else ctx.pathField false value)
  let expanded := interpolate ctx.env value
  if kind == some .number || kind == some .nullableNumber then
    if let some n := Numeric.parse? expanded then return n
  if key == "umask" then return Umask.read expanded
  return .text expanded

/-- parse-field trims a whole list before looking for blank lines.
    Each resulting item later passes through field on its own. -/
def splitFieldList (value : String) : List String :=
  (JS.trim value).splitOn "\n\n"

def environmentItems (key value : String) : List String :=
  if (kinds.lookup key).any Kind.multiple then splitFieldList value else [value]

def environmentEntry (entry : String × String) : Option (String × Json) := do
  guard (!entry.2.isEmpty)
  return (← envKey? entry.1, .str entry.2)

/-- loadEnv fills a JS object first. Normalized aliases keep their first
    position while the last nonempty value wins. Interpolation happens
    only on the resulting object and can itself merge two names. -/
def environmentFields (env : Environment) : Json.Fields :=
  (Json.object (env.filterMap environmentEntry)).fields

def dynamicPaths := ["globalconfig", "global-ignore-file"]

/-- Keep dynamic path writes separate until the inherited setter has
    been resolved. Other aliases follow ordinary JS property ordering. -/
def orderedAssignments (entries : Json.Fields) : Json.Fields :=
  if !entries.any (fun p => dynamicPaths.contains p.1) then (Json.object entries).fields
  else
    let fields := entries.foldl (fun acc (k,v) =>
      if dynamicPaths.contains k then acc ++ [(k,v)] else Json.put k v acc) []
    let (indices,other) := fields.partition fun p => (Json.index? p.1).isSome
    (Json.object indices).fields ++ other

def expandedFields (env : Environment) (entries : Json.Fields) : Json.Fields :=
  (Json.object (entries.map fun (k,v) => (interpolate env k,v))).fields

def environmentFrom (ctx : Context) (entries : Json.Fields) (retainWrites := false) : Layer :=
  let assigned := if retainWrites then
      orderedAssignments (entries.map fun (k,v) => (interpolate ctx.env k,v))
    else expandedFields ctx.env entries
  let bindings := (assigned.flatMap fun (key,value) =>
    (environmentItems key (value.string?.getD "")).map fun v =>
      (key, field ctx key (.text v))).reverse
  {bindings, declaredKeys := some (entries.map Prod.fst)}

def environmentLayer (ctx : Context) : Layer := environmentFrom ctx (environmentFields ctx.env)

def fromEnvironment (ctx : Context) : Bindings := (environmentLayer ctx).bindings

namespace Ini

def flatValue : Json → Value
  | .str s => .text s
  | .num n => .number n
  | .bool b => .flag b
  | .null => .null
  | other => .text (Inspect.asString other)

def flatValues : Json → List Value
  | .obj _ => []
  | .arr [] => [.emptyList]
  | .arr xs => xs.map flatValue
  | other => [flatValue other]

/-- Scalar and list projection. A section must never introduce its keys
    into the top-level configuration. A binding group is newest first. -/
def Document.flat (doc : Document) : Bindings :=
  (doc.entries.flatMap fun (k,v) => (flatValues v).map (k,·)).reverse

def parse (input : String) : Bindings := (decode input).flat

/-- A raw array for a scalar option is left alone. A list option expands
    its elements separately. Only a string supplied as the whole list
    is split at blank lines. -/
def fileValue (ctx : Context) (key : String) (isSection : Bool) (raw : Json) : Value :=
  let many := (kinds.lookup key).any Kind.multiple
  let element := fun v => (field ctx key (Value.ofJson v)).slot
  match raw with
  | .arr xs => .sequence (if many then xs.map element else xs.map some)
  | .obj fields => .record isSection fields
  | .str s =>
    if many then .sequence ((splitFieldList s).map fun text => element (.str text))
    else field ctx key (.text s)
  | other => Value.ofJson other

def classify (isSection missing : Bool) (slot : Option Json) : ArrayItem :=
  if missing then .hole
  else match slot with
    | some (.obj fields) => if isSection then .section fields else .value slot
    | _ => .value slot

/-- Annotate just the array path leading to this section. An unmodified
    JSON child needs no extra representation. -/
def markItem (item : ArrayItem) : List Nat → ArrayItem
  | [] => match item with
    | .value (some (.obj fields)) => .section fields
    | x => x
  | i :: rest =>
    match item with
    | .nested xs => .nested (xs.modify i (fun x => markItem x rest))
    | .value (some (.arr xs)) =>
      .nested ((xs.map fun x => ArrayItem.value (some x)).modify i (fun x => markItem x rest))
    | x => x

def markSlot (items : List ArrayItem) : List Nat → List ArrayItem
  | [] => items
  | i :: rest => items.modify i (fun x => markItem x rest)

/-- Only an array that actually contains an overflow needs the extra
    representation. Unrelated entries keep their normal parse-field values. -/
def readItem (j : Json) : ArrayItem :=
  match j with
  | .num n => if overflow n then .infinity (n.mantissa < 0) else .value (some j)
  | .arr xs => .nested (xs.map readItem)
  | _ => .value (some (project j))
termination_by sizeOf j
decreasing_by decreasing_tactic

def annotateSlot (missing : Bool) (slot : Option Json) : ArrayItem :=
  if missing then .hole else
    match slot with
    | some j => if hasOverflow j then readItem j else classify false false slot
    | none => .value none

def Document.annotate (doc : Document) (name : String) (v : Value) : Value := Id.run do
  if let .number n := v then return if overflow n then numeric n else v
  if let .record sectionObject fields := v then
    return .record sectionObject (fields.map fun (key,item) => (key,project item))
  let .sequence slots := v | return v
  let paths := doc.arraySections.filterMap fun (key,indices) => if key == name then some indices else none
  if paths.isEmpty && !doc.sparse.gaps.any (·.path == [name]) &&
      !(slots.any (·.any hasOverflow)) then return v
  let items := slots.mapIdx fun i slot => annotateSlot (doc.sparse.missing [name] i) slot
  return .indexed (paths.foldl markSlot items)

end Ini

/-- Keep the name first inserted after interpolation and the value last
    assigned to that name, even if two source spellings expand identically. -/
def parseDocument (ctx : Context) (doc : Ini.Document) : Bindings :=
  let names := orderedAssignments (doc.entries.map fun (raw, _) => (interpolate ctx.env raw, .str raw))
  names.reverse.filterMap fun (key, v) => do
    let name ← v.string?
    let raw ← doc.entries.lookup name
    return (key, doc.annotate name (Ini.fileValue ctx key (doc.sections.contains name) raw))

/-- Flat interface for consumers of scalar bindings. The runtime retains
    the complete object and array shape from parseDocument. -/
def parseFile (ctx : Context) (input : String) : Bindings :=
  (parseDocument ctx (Ini.forLoad input)).flatMap fun (key, value) =>
    let items := match value with
      | .record .. | .sequence [] => Ini.flatValues value.json
      | .sequence xs => xs.map Value.ofSlot
      | .indexed xs => Value.presentItems xs
      | v => [v]
    (items.map (key,·)).reverse

end Vnpm.Config
