import Vnpm.Data.Object
import Vnpm.Lockfile.Spec
import Vnpm.Data.NameOrder

namespace Vnpm.Lockfile.Yarn

open Package Config

structure Entry where
  specs : List String
  data : Json := .obj []
  deriving Repr, BEq

structure SyntaxError where
  position : Nat
  line : Nat
  content : String
  deriving Repr

structure Table where
  groups : Array Entry := #[]
  index : Std.HashMap String Nat := {}
  error : Option SyntaxError := none
  deriving Repr

def Table.lookup (t : Table) (spec : String) : Option Json :=
  t.index[spec]?.bind fun i => t.groups[i]?.map (·.data)

def Table.push (t : Table) (e : Entry) : Table :=
  let index := e.specs.foldl (fun a k => a.insert k t.groups.size) t.index
  {t with index, groups := t.groups.push e}

def endQuote (s : String) : Bool :=
  let body := s.dropEnd 1
  let slashes := (body.takeEndWhile (· == '\\')).toString.length
  s.endsWith "\"" && slashes < body.toString.length && slashes % 2 == 0

/-- Match Arborist's parser, including its joining of delimited pieces
    within quoted values without reinserting the delimiter. -/
def splitChunks (chunks : List String) : List String := Id.run do
  let mut result := #[]
  let mut openText := none
  for chunk in chunks do
    if let some prev := openText then
      if endQuote chunk then
        result := result.push (prev ++ (chunk.dropEnd 1).toString)
        openText := none
      else openText := some (prev ++ chunk)
    else if chunk.startsWith "\"" then
      let word := (chunk.drop 1).toString
      if word.endsWith "\"" && !word.toList.any (fun c => ['\r','\n','\u2028','\u2029'].contains c) then
        result := result.push (word.dropEnd 1).toString
      else openText := some word
    else result := result.push (SemVer.trim chunk)
  return result.toList ++ openText.toList

def split (s : String) (specs : Bool) : List String :=
  let raw := s.splitOn (if specs then "," else " ")
  let chunks := if specs then
    raw.head?.toList ++ raw.tail.map (fun chunk => (chunk.dropWhile (· == ' ')).toString)
    else raw
  splitChunks chunks

def single (s : String) := !s.isEmpty && !s.toList.any SemVer.whitespace

inductive Event where
  | comment | blank | header (text : String) | section (name : String)
  | assignment (nested : Bool) (text : String) | invalid
  deriving Repr, DecidableEq

/-- Literal spaces determine indentation and separate a key from its
    value. A value must have at least one character before unquoting. -/
def classify (line : String) : Event := Id.run do
  if line.startsWith "#" then return .comment
  if line.isEmpty then return .blank
  if line.contains '\u2028' || line.contains '\u2029' then return .invalid
  if let some raw := line.dropSuffix? ":" then
    if raw.toString.toList.head?.any (!SemVer.whitespace ·) then return .header raw.toString
    if let some field := raw.toString.dropPrefix? "  " then
      if single field.toString then return .section field.toString
  let some raw := line.dropPrefix? "  " | return .invalid
  let nested := raw.startsWith "  "
  let text := if nested then (raw.drop 2).toString else raw.toString
  let key := (text.takeWhile (· != ' ')).toString
  if single key && key.length + 1 < text.length then return .assignment nested text
  return .invalid

structure Row where
  event : Event
  source : SyntaxError
  deriving Repr

/-- The upstream line matcher is unanchored. After an embedded bare CR
    only its suffix participates, but offsets include all UTF-16 units. -/
def row (start lineNo : Nat) (raw : String) : Row :=
  let body := (raw.dropSuffix "\r").toString
  let text := (body.takeEndWhile (· != '\r')).toString
  let cr := if raw.endsWith "\r" then "\r" else ""
  let position := start + (Utf16.length body - Utf16.length text)
  ⟨classify text, ⟨position,lineNo,text ++ cr ++ "\n"⟩⟩

def scan (text : String) : Array Row := Id.run do
  let lines := text.splitOn "\n"
  let raw := if text.endsWith "\n" then lines.dropLast else lines
  let mut rows := #[]
  let mut offset := 0
  for part in raw do
    rows := rows.push (row offset (rows.size + 1) part)
    offset := offset + Utf16.length part + 1
  return rows

def scalar (key value : String) : String :=
  if key == "resolved" then (value.takeWhile (· != '#')).toString else value

def update (entry : Entry) (sub : Option String) (action : Event) :
    Option (Entry × Option String) := do
  let data := entry.data
  match action with
  | .section k => return ({entry with data := data.set k (.obj [])}, some k)
  | .assignment nested text =>
    let [key, val] := split text false | none
    if nested then
      let field ← sub
      let .obj pairs := data.get field | none
      let data := data.set field ((Json.obj pairs).set key (.str val))
      return ({entry with data}, sub)
    return ({entry with data := data.set key (.str (scalar key val))}, sub)
  | _ => none

structure Reader where
  out : Table := {}
  block : Option Entry := none
  section? : Option String := none
  deriving Repr

def Reader.finish (s : Reader) : Table :=
  match s.block with
  | none => s.out
  | some e => s.out.push e

def Reader.step (s : Reader) : Event → Option Reader
  | .comment => some s
  | .blank => some {out := s.finish}
  | .header raw => some {
    out := s.finish
    block := some {specs := (split raw true).eraseDups}
  }
  | event => do
    let (e,key) ← update (← s.block) s.section? event
    return {s with block := some e, section? := key}

def Reader.consume (s : Reader) : List Row → Table
  | [] => s.finish
  | item :: rest =>
    match s.step item.event with
    | some next => next.consume rest
    | none => {s.finish with error := some item.source}

def parse (text : String) : Table := Reader.consume {} (scan text).toList

def quote (s : String) :=
  if s.startsWith "true" || s.startsWith "false" ||
      s.toList.any (fun c => SemVer.whitespace c || ":\\\",[]".contains c) ||
      !s.toList.head?.any Char.isAlpha then Json.quote s
  else s

def priorities := ["name", "version", "uid", "resolved", "integrity", "registry", "dependencies"]

def rank (field : String) := priorities.idxOf field

/-- Only keys of a group that needs external ranks enter the query. -/
def neededNames (names : List String) : List String :=
  if NameOrder.printable names then [] else names

def ordered? {α : Type} (order : Option NameOrder.Table) (xs : List α) (name : α → String) :
    Option (List α) :=
  if NameOrder.printable (xs.map name) then some (Collate.sortBy xs name)
  else NameOrder.sortBy? order xs name

def fieldTextM {m : Type → Type} [Monad m] (sort : Json.Fields → m Json.Fields)
    (k : String) (value : Json) : m (List String) := do
  match value with
  | .null | .obj [] => return []
  | .obj pairs =>
    return ("  " ++ k ++ ":") :: ((← sort pairs).map fun (key, v) =>
      "    " ++ quote key ++ " " ++ (v.string?.map quote).getD v.render)
  | _ => return ["  " ++ k ++ " " ++ (if k == "integrity" then value.string?.getD "" else value.render)]

def localFields (pairs : Json.Fields) : Id Json.Fields := Collate.sortBy pairs Prod.fst

def fieldText (k : String) (value : Json) : List String :=
  Id.run (fieldTextM localFields k value)

def formatEntry (specs lines : List String) : String :=
  String.intercalate "\n" ((String.intercalate ", " specs ++ ":") :: lines)

def prioritize (fields : Json.Fields) : Json.Fields :=
  fields.mergeSort fun a b => rank a.1 <= rank b.1

def Entry.renderM {m : Type → Type} [Monad m] (e : Entry)
    (specs : m (List String)) (sort : Json.Fields → m Json.Fields) : m String := do
  let keys ← specs
  let fields := prioritize (← sort e.data.fields)
  let body ← fields.mapM fun (k,v) => fieldTextM sort k v
  return formatEntry (keys.map quote) body.flatten

def Entry.render (e : Entry) : String :=
  Id.run (e.renderM (Collate.sortBy e.specs id) localFields)

def Entry.checked (e : Entry) (order : Option NameOrder.Table) : Option String :=
  e.renderM (ordered? order e.specs id) (fun fields => ordered? order fields Prod.fst)

def Table.active (t : Table) : List Entry :=
  t.groups.toList.zipIdx.filterMap fun (e, i) =>
    if e.specs.any (fun s => t.index[s]? == some i) then some e else none

def Table.body (t : Table) (order : Option NameOrder.Table) : Option (List String) :=
  t.active.mapM (·.checked order)

def formatFile (body : List String) : String :=
  "# THIS IS AN AUTOGENERATED FILE. DO NOT EDIT THIS FILE DIRECTLY.\n# yarn lockfile v1\n\n\n" ++
    String.intercalate "\n\n" body ++ "\n"

/-- Yarn compares the full dequoted entry. When two headers collate
    equally, even a later version or dependency may break the tie. -/
def fileKey (entry : String) : String := entry.replace "\"" ""

def fileNames (body : List String) : List String :=
  let names := body.map fileKey
  if NameOrder.printable (names.map (·.replace "\n" "")) then [] else names

def orderFile? (order : Option NameOrder.Table) (body : List String) : Option (List String) :=
  if (fileNames body).isEmpty then some (Collate.sortBy body fileKey)
  else NameOrder.sortBy? order body fileKey

def Table.render (t : Table) : String :=
  formatFile (Collate.sortBy (t.active.map Entry.render) fileKey)

def registryPath (raw host : String) : Option String :=
  ["https://", "http://"].findSome? fun scheme =>
    (raw.dropPrefix? (scheme ++ host ++ "/")).map (·.toString)

def normalize (url : String) : String :=
  match registryPath url "registry.yarnpkg.com" with
  | none => url
  | some rest => "https://registry.npmjs.org/" ++ rest

structure Hint where
  spec : Spec.Result
  resolved : String
  integrity : Option String
  deriving Repr

def registrySource (registry : Bool) (url : String) : Bool :=
  registry && (registryPath (normalize url) "registry.npmjs.org").isSome

def pin (name version url : String) (tarball : Option (String × String)) : String :=
  match tarball with
  | none => url
  | some (found, v) =>
    if name == found && version == v then v else "npm:" ++ found ++ "@" ++ v

def effective (spec : Spec.Result) (version url : String) : String :=
  if registrySource spec.registry url then
    let name := spec.request.name.getD ""
    pin name version url (Legacy.fromTgz name url)
  else url

def check (ctx : Spec.Context) (t : Table) (locked : Bool) (spec : Spec.Result) :
    Except Spec.Error (Option Hint) := do
  if locked then return none
  let some entry := t.lookup spec.request.raw | return none
  let version := entry.text "version"
  let url := entry.text "resolved"
  if version.isEmpty || url.isEmpty then return none
  let wanted := effective spec version url
  let name := spec.request.name.getD "undefined"
  let target ← Spec.parse ctx (name ++ "@" ++ wanted)
  return some ⟨target, normalize url, (entry.get "integrity").string?⟩

end Vnpm.Lockfile.Yarn
