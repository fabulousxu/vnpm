import Vnpm.Config.IniArray
import Vnpm.Data.ManifestJson
import Vnpm.Data.Inspect

namespace Vnpm.Config.Ini

/-- Keep the source key order and unexpanded values. Section objects have
    no prototype, unlike object literals read from quoted JSON. -/
structure Document where
  entries : Json.Fields := []
  sections : List String := []
  arraySections : List (String × List Nat) := []
  sparse : Sparse := {}
  deriving Repr, BEq

private def quoted (s : String) : Bool :=
  (s.startsWith "\"" && s.endsWith "\"") || (s.startsWith "'" && s.endsWith "'")

/-- Comments only start outside quotes and after an even number of slashes. -/
def unescape (s : String) : String := Id.run do
  let mut out := ""
  let mut escaped := false
  for c in s.toList do
    if escaped then
      if !"\\#;".toList.contains c then out := out.push '\\'
      out := out.push c
      escaped := false
    else if c == '\\' then escaped := true
    else if c == '#' || c == ';' then break
    else out := out.push c
  if escaped then out := out.push '\\'
  return JS.trim out

/-- Keep finite decimal magnitudes until we know whether a quoted INI
    value is being read by parse-field or serialized to JSON. Beyond 309
    powers of ten every nonzero integer coefficient overflows binary64. -/
def magnitude (n : Decimal) (negative : Bool) (power : Nat) : Decimal :=
  let shift := (if negative then -(power : Int) else power) - n.exponent
  ⟨n.mantissa * (10 : Int) ^ min 309 shift.toNat, (-shift).toNat⟩

def numeric (n : Decimal) :=
  Numeric.convert (n.mantissa < 0) n.mantissa.natAbs (-(n.exponent : Int))

open Std.Internal.Parsec Std.Internal.Parsec.String in
def number : Parser Json := do
  let (value,negative,power) ← Decimal.parts fun d => ManifestJson.exponent d <$> many1Chars digit
  let n := magnitude value negative power
  match numeric n with
  | .number x => return .num x
  | _ => return .num n

/-- Non-finite numbers must stay distinct from a literal null for
    String(), Boolean(), array joins, length checks and nopt. -/
def overflow (n : Decimal) : Bool :=
  -- Small coefficients divided by a power of ten cannot overflow.
  n.mantissa.natAbs ≥ (2 : Nat) ^ 53 && !(numeric n matches .number _)

def hasOverflow (value : Json) : Bool :=
  match value with
  | .num n => overflow n
  | .arr xs => xs.attach.any (fun x => hasOverflow x.val)
  | .obj xs => xs.attach.any (fun x => hasOverflow x.val.2)
  | _ => false
termination_by sizeOf value
decreasing_by
  · have h := List.sizeOf_lt_of_mem x.property
    simp_wf
    omega
  · have h := List.sizeOf_lt_of_mem x.property
    cases eq : x.val
    simp [eq] at h ⊢
    omega

def project (value : Json) (stringify : Bool := false) : Json :=
  match value with
  | .num n => if overflow n then
      if stringify then .str (numeric n).render else .null
    else value
  | .arr xs => .arr (xs.map (project · stringify))
  | .obj xs => .obj (xs.map fun p => (p.1, project p.2 stringify))
  | other => other
termination_by sizeOf value
decreasing_by
  · decreasing_tactic
  · rename_i hp
    have h := List.sizeOf_lt_of_mem hp
    cases p
    simp_all
    omega

def readToken (raw : String) : Json :=
  let text := JS.trim raw
  if !quoted text then .str (unescape text)
  else
    let body := if text.startsWith "'" then ((text.drop 1).dropEnd 1).toString else text
    match Json.parseWith number body with
    | .ok j => j
    | .error _ => .str body

def unquote (value : String) : String := Inspect.asString (project (readToken value) true)

def scalar (raw : String) : Json :=
  match readToken raw with
  | .str "true" => .bool true
  | .str "false" => .bool false
  | .str "null" => .null
  | other => other

def appendValue (array : Bool) (old : Option Json) (v : Json) : Json :=
  match old with
  | some (.arr xs) => .arr (xs ++ [v])
  | some prev => if array then .arr [prev, v] else v
  | none => if array then .arr [v] else v

def putValue (entries : Json.Fields) (key : String) (array : Bool) (value : Json) : Json.Fields :=
  if key == "__proto__" then entries
  else Json.put key (appendValue array (entries.lookup key) value) entries

def assignment? (line : String) : Option (String × Bool × Json) := do
  let raw :: parts := line.splitOn "=" | none
  guard (!raw.isEmpty)
  let key := unquote raw
  let array := key.length > 2 && key.endsWith "[]"
  let name := if array then (key.dropEnd 2).toString else key
  let value := if parts.isEmpty then Json.bool true else scalar (String.intercalate "=" parts)
  return (name, array, value)

def decodeLine (entries : Json.Fields) (line : String) : Json.Fields :=
  match assignment? line with
  | none => entries
  | some (key, array, value) => putValue entries key array value

def decodeSlot (s : Sparse) (name : String) (xs : List Json) (line : String) : List Json × Sparse :=
  match assignment? line with
  | none => (xs,s)
  | some (key, array, value) =>
    let old := getProperty? s [name] xs key
    -- A JS array always owns length. Even a length[] line assigns a
    -- scalar after wrapping the previous length and coercing it back.
    setProperty s [name] xs key (if key == "length" then value else appendValue array old value)

def section? (line : String) : Option String := do
  guard (line.startsWith "[")
  let text := (line.dropEndWhile JS.whitespace).toString
  guard (text.endsWith "]")
  let name := ((text.drop 1).dropEnd 1).toString
  guard (!name.contains ']')
  return unquote name

private def truthy : Json → Bool
  | .null => false
  | .bool b => b
  | .num n => n.mantissa != 0
  | .str s => !s.isEmpty
  | _ => true

/-- Only the literal INI key and its unexpanded value control this notice. -/
def Document.declaredPrefix (doc : Document) : Bool :=
  (doc.entries.lookup "prefix").any truthy

structure Reader where
  doc : Document := {}
  current : Option String := none

def openSection (doc : Document) (name : String) : Document :=
  if name == "__proto__" || (doc.entries.lookup name).any truthy then doc
  else {doc with entries := Json.put name (.obj []) doc.entries, sections := name :: doc.sections}

def readEntry (doc : Document) (current : Option String) (line : String) : Document :=
  match current with
  | none => { doc with entries := decodeLine doc.entries line }
  | some name =>
    if name == "__proto__" then doc
    else match doc.entries.lookup name with
      | some (.arr xs) =>
        let (ys, sparse) := decodeSlot doc.sparse name xs line
        { doc with entries := Json.put name (.arr ys) doc.entries, sparse }
      | some (.obj xs) => { doc with entries := Json.put name (.obj (decodeLine xs line)) doc.entries }
      | _ => doc

def step (state : Reader) (raw : String) : Reader :=
  let line := JS.trim raw
  if line.isEmpty || line.startsWith "#" || line.startsWith ";" || state.doc.sparse.error.isSome then state
  else match section? raw with
    | some name => ⟨openSection state.doc name, some name⟩
    | none => { state with doc := readEntry state.doc state.current raw }

/-- Only a dot with no immediately preceding backslash delimits sections.
    A literal backslash is retained here, including in parent names. -/
def splitSections (name : String) : List String := Id.run do
  let mut part := ""
  let mut out := #[]
  for c in name.toList do
    if c == '.' && !part.endsWith "\\" then
      out := out.push part
      part := ""
    else part := part.push c
  return out.toList ++ [part]

def nest (s : Sparse) (entries : Json.Fields) (leaf : String) (value : Json) (parents : List String)
    (sectionLeaf := false) : Json.Fields × Sparse :=
  match parents with
  | [] => (Json.put leaf value entries, s)
  | key :: rest =>
    let old := (entries.lookup key).getD (.obj [])
    let (child, sparse) := insertAt s [key] old value (rest ++ [leaf]) sectionLeaf
    (Json.put key child entries, sparse)

/-- The original name is still accessible until the end of the pass.
    An escaped root already renamed in the result shares its children with it. -/
def parentKeys (moved : List String) : List String → List String
  | [] => []
  | first :: rest => (if moved.contains first then first.replace "\\." "." else first) :: rest

/-- A dotted root already copied to a nested destination only shares the
    escaped object's identity if that copy happened after the rename.
    The list of removals is kept in reverse chronological order. -/
def resolveParents (moved parents : List String) : List String :=
  match parentKeys moved parents, parents with
  | first :: rest, raw :: _ =>
    if (moved.takeWhile (· != raw)).contains first then first.splitOn "." ++ rest
    else first :: rest
  | _, _ => []

def sectionValue : Json → Bool
  | .obj _ | .null => true
  | _ => false

/-- Only arrays contribute descendants to Array.join. Once the traversal
    reaches an ordinary object it is the object's own conversion that matters.
    A scalar used as an intermediate parent becomes a new section. -/
def slotTarget (xs : List Json) (isSection : Bool) :
    List String → Option (List Nat × Bool)
  | [] => none
  | key :: rest => do
    let i ← Json.index? key
    if rest.isEmpty then return ([i],isSection)
    match xs[i]? with
    | some (.arr children) =>
      let (indices, mark) ← slotTarget children isSection rest
      return (i :: indices, mark)
    | some (.obj _) => none
    | _ => return ([i],true)

abbrev Sections := List (String × List Nat)

/-- A replacement removes the old identity and all marks below it. -/
def recordSlot (marks : Sections) (entries : Json.Fields) (parents : List String)
    (leaf : String) (isSection : Bool) : Sections := Id.run do
  let root :: rest := parents | return marks
  let some (.arr xs) := entries.lookup root | return marks
  let some (path, mark) := slotTarget xs isSection (rest ++ [leaf]) | return marks
  let keep := marks.filter fun (k,p) => k != root || !path.isPrefixOf p
  return if mark then (root,path) :: keep else keep

/-- Resolve dotted names only after all lines have been read. A later
    parent can therefore supply its own fields before a previously seen child. -/
def regroup (doc : Document) : Document := Id.run do
  let mut entries := (Json.object doc.entries).fields
  let mut sections := doc.sections
  let mut marked := doc.arraySections
  let mut sparse := doc.sparse
  let mut remove := []
  for (key, _) in entries do
    if sparse.error.isSome then break
    let some value := entries.lookup key | continue
    if !sectionValue value then continue
    let value := match value with
      | .obj xs => Json.object xs
      | v => v
    entries := Json.put key value entries
    if !key.contains '.' then continue
    let parts := splitSections key
    let parents := parts.dropLast.filter (· != "__proto__")
    let last := (parts.getLast?).getD ""
    let leaf := last.replace "\\." "."
    if parents.isEmpty && leaf == last then continue
    let parents := resolveParents remove parents
    match parents with
    | [] => if sections.contains key then sections := leaf :: sections
    | first :: _ =>
      match entries.lookup first with
      | some (.obj _) => pure ()
      | some (.arr _) => pure ()
      | _ => sections := first :: sections
    marked := recordSlot marked entries parents leaf (sections.contains key)
    let (updated, next) := nest sparse entries leaf value parents (sections.contains key)
    entries := updated
    sparse := next
    remove := key :: remove
  let kept := entries.filter fun p => !remove.contains p.1
  return ⟨(Json.object kept).fields, sections.filter (!remove.contains ·), marked, sparse⟩

def forLoad (input : String) : Document :=
  regroup (((input.replace "\r" "\n").splitOn "\n").foldl step {}).doc

/-- The JSON and ini.stringify views serialize non-finite numbers as null.
    Config loading reads the intermediate object instead. -/
def decode (input : String) : Document :=
  let doc := forLoad input
  {doc with entries := doc.entries.map fun (k,v) => (k, project v)}

def safe (value : String) : String :=
  if value.contains '=' || value.contains '\r' || value.contains '\n' || value.startsWith "[" ||
      (value.length > 1 && quoted value) || value != JS.trim value then Json.quote value
  else (value.replace ";" "\\;").replace "#" "\\#"

private def encodeScalar : Json → String
  | .str s => safe s
  | v => v.render

def encodeFields (entries : Json.Fields) (s : Sparse := {}) (path : List String := []) : String :=
  String.intercalate "\n" (entries.flatMap fun (key, value) =>
    match value with
    | .obj _ => []
    | .arr xs => xs.mapIdx fun i x =>
      let item := if s.missing (key :: path) i then "undefined" else encodeScalar x
      safe (key ++ "[]") ++ "=" ++ item
    | x => [safe key ++ "=" ++ encodeScalar x])

def childName (parent key : String) : String :=
  (if parent.isEmpty then "" else parent ++ ".") ++ String.intercalate "\\." (splitSections key)

def encodeTree (s : Sparse) (path : List String) (name : String) (j : Json) : String :=
  match j with
  | .obj xs =>
    let fields := encodeFields xs s path
    let header := if fields.isEmpty || name.isEmpty then "" else "[" ++ safe name ++ "]\n"
    let children := xs.map fun p => encodeTree s (p.1 :: path) (childName name p.1) p.2
    String.intercalate "\n\n" (((header ++ fields) :: children).filter (!·.isEmpty))
  | _ => ""
termination_by sizeOf j
decreasing_by
  rename_i hp
  have h := List.sizeOf_lt_of_mem hp
  cases p
  simp_all
  omega

def encode (doc : Document) : String :=
  let contents := JS.trim (encodeTree doc.sparse [] "" (.obj doc.entries))
  if contents.isEmpty then "" else contents ++ "\n"

end Vnpm.Config.Ini
