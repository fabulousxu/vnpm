import Vnpm.Config.Input
import Vnpm.Data.Json

namespace Vnpm.Config.Ini

/-- Save the unexpanded values and array markers. Keys before any section belong
    to the top level. Sections must survive writes to unrelated config keys. -/
structure Document where
  entries : Json.Fields := []
  sections : List (String × Json.Fields) := []
  deriving Repr, BEq

private def scalar (text : String) : Json :=
  match text with
  | "true" => .bool true
  | "false" => .bool false
  | "null" => .null
  | _ => .str text

private def decodeLine (entries : Json.Fields) (line : String) : Json.Fields := Id.run do
  let key :: parts := line.splitOn "=" | return entries
  let key := unquote key
  let array := key.length > 2 && key.endsWith "[]"
  let key := if array then (key.dropEnd 2).toString else key
  if key == "__proto__" || key.isEmpty then return entries
  let value := if parts.isEmpty then Json.bool true else scalar (unquote (String.intercalate "=" parts))
  let updated := match entries.lookup key with
    | some (.arr xs) => Json.arr (xs ++ [value])
    | some old => if array then .arr [old, value] else value
    | none => if array then .arr [value] else value
  return Json.put key updated entries

def decode (input : String) : Document := Id.run do
  let mut entries := []
  let mut sections : List (String × Json.Fields) := []
  let mut current := ""
  for raw in (input.replace "\r" "\n").splitOn "\n" do
    let line := raw.trimAscii.toString
    if line.isEmpty || line.startsWith "#" || line.startsWith ";" then continue
    if raw.startsWith "[" && line.endsWith "]" then
      current := unquote ((line.drop 1).dropEnd 1).toString
      continue
    if current.isEmpty then
      entries := decodeLine entries line
    else if current != "__proto__" then
      let fields := decodeLine ((sections.lookup current).getD []) line
      sections := (sections.filter (·.1 != current)) ++ [(current, fields)]
  return ⟨entries, sections⟩

def safe (value : String) : String :=
  let quoted := (value.startsWith "\"" && value.endsWith "\"") ||
    (value.startsWith "'" && value.endsWith "'")
  if value.contains '=' || value.contains '\r' || value.contains '\n' || value.startsWith "[" ||
      (value.length > 1 && quoted) || value != value.trimAscii.toString then Json.quote value
  else (value.replace ";" "\\;").replace "#" "\\#"

private def encodeScalar : Json → String
  | .str s => safe s
  | v => v.render

def encodeFields (entries : Json.Fields) : String :=
  String.intercalate "\n" (entries.flatMap fun (key, value) =>
    match value with
    | .arr xs => xs.map fun x => safe (key ++ "[]") ++ "=" ++ encodeScalar x
    | x => [safe key ++ "=" ++ encodeScalar x])

def encode (doc : Document) : String :=
  let sections := doc.sections.map fun (name, fields) =>
    "[" ++ safe name ++ "]\n" ++ encodeFields fields
  let contents := (String.intercalate "\n\n" (encodeFields doc.entries :: sections)).trimAscii.toString
  if contents.isEmpty then "" else contents ++ "\n"

end Vnpm.Config.Ini
