import Vnpm.Data.Object
import Vnpm.Lockfile.Spec
import Vnpm.Data.Collate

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
def split (s : String) (specs : Bool) : List String := Id.run do
  let raw := s.splitOn (if specs then "," else " ")
  let chunks := if specs then raw.map (fun chunk => (chunk.dropWhile (· == ' ')).toString) else raw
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
      if word.endsWith "\"" then result := result.push (word.dropEnd 1).toString
      else openText := some word
    else result := result.push (SemVer.trim chunk)
  return result.toList ++ openText.toList

def single (s : String) := !s.isEmpty && !s.toList.any SemVer.whitespace

def update (entry : Entry) (sub : Option String) (line : String) : Option (Entry × Option String) := do
  let some raw := line.dropPrefix? "  " | none
  let data := entry.data
  if raw.endsWith ":" && single raw.toString then
    let k := (raw.dropEnd 1).toString
    return ({entry with data := data.set k (.obj [])}, some k)
  let nested := raw.startsWith "  "
  let trimmed := if nested then (raw.drop 2).toString else raw.toString
  let [key, val] := split trimmed false | none
  guard (single ((trimmed.splitOn " ").headD "") && !(trimmed.endsWith " "))
  if nested then
    let field ← sub
    let data := data.set field ((data.get field).set key (.str val))
    return ({entry with data}, sub)
  let value := if key == "resolved" then (val.takeWhile (· != '#')).toString else val
  return ({entry with data := data.set key (.str value)}, sub)

def parse (text : String) : Table := Id.run do
  let lines := text.splitOn "\n"
  let mut out : Table := {}
  let mut block : Option Entry := none
  let mut sub := none
  let mut offset := 0
  for (raw, i) in lines.zipIdx do
    let start := offset
    offset := offset + Utf16.length raw + 1
    let line := (raw.dropSuffix "\r").toString
    if line.startsWith "#" then continue
    let header := line.endsWith ":" && line.toList.head?.any (!SemVer.whitespace ·)
    if header || line.isEmpty then
      if let some e := block then out := out.push e
      block := if header then some {specs := (split (line.dropEnd 1).toString true).eraseDups} else none
      sub := none
      continue
    if let some (e, key) := block.bind (update · sub line) then
      block := some e
      sub := key
    else
      if let some e := block then out := out.push e
      return {out with error := some ⟨start, i + 1, raw ++ "\n"⟩}
  if let some e := block then out := out.push e
  return out

def quote (s : String) :=
  if s.startsWith "true" || s.startsWith "false" ||
      s.toList.any (fun c => SemVer.whitespace c || ":\\\",[]".contains c) ||
      !s.toList.head?.any Char.isAlpha then Json.quote s
  else s

def rank (field : String) :=
  ["name", "version", "uid", "resolved", "integrity", "registry", "dependencies"].idxOf field

def fieldText (k : String) (value : Json) : List String :=
  match value with
  | .null => []
  | .obj [] => []
  | .obj pairs =>
    ("  " ++ k ++ ":") :: ((Collate.sortBy pairs Prod.fst).map fun (key, v) =>
      "    " ++ quote key ++ " " ++ (v.string?.map quote).getD v.render)
  | _ => ["  " ++ k ++ " " ++ (if k == "integrity" then value.string?.getD "" else value.render)]

def Entry.render (e : Entry) : String :=
  let sorted := (Collate.sortBy e.data.fields Prod.fst).mergeSort (fun a b => rank a.1 <= rank b.1)
  let header := String.intercalate ", " ((Collate.sortBy e.specs id).map quote) ++ ":"
  String.intercalate "\n" (header :: sorted.flatMap (fun (k, v) => fieldText k v))

def Table.active (t : Table) : List Entry :=
  t.groups.toList.zipIdx.filterMap fun (e, i) =>
    if e.specs.any (fun s => t.index[s]? == some i) then some e else none

def Table.render (t : Table) : String :=
  let body := Collate.sortBy (t.active.map Entry.render) (·.replace "\"" "")
  "# THIS IS AN AUTOGENERATED FILE. DO NOT EDIT THIS FILE DIRECTLY.\n# yarn lockfile v1\n\n\n" ++
    String.intercalate "\n\n" body ++ "\n"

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

def effective (spec : Spec.Result) (version url : String) : String := Id.run do
  if !spec.registry || (registryPath (normalize url) "registry.npmjs.org").isNone then return url
  let name := spec.request.name.getD ""
  let some (found, v) := Legacy.fromTgz name url | return url
  if name == found && version == v then return v
  return "npm:" ++ found ++ "@" ++ v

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
