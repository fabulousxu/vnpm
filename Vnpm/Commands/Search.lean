import Vnpm.Registry.Search
import Vnpm.Runtime.Registry
import Vnpm.Data.Terminal

namespace Vnpm.SearchCommand

open CLI Config Vnpm.Runtime Registry.Search Terminal

def keywords (data : Json) : List String := Id.run do
  if let .arr items := data then return (items.filterMap Json.string?).map strip
  let .str raw := data | return []
  let separator := fun (c : Char) => c == ',' || c.isWhitespace
  let start := (raw.takeWhile (!separator ·)).toString
  if start.length == raw.length then return [strip raw]
  let rest := ((raw.drop start.length).dropWhile separator).toString
  return (strip (start ++ " " ++ rest)).splitOn " "

def highlight (s term : String) : String := Id.run do
  if term.isEmpty then return s
  let mut input := s
  let mut out := ""
  for part in s.toLower.splitOn term do
    let piece := (input.take part.length).toString
    let tail := input.drop part.length
    let hit := (tail.take term.length).toString
    out := out ++ piece ++ paint true "36" "39" hit
    input := (tail.drop term.length).toString
  return out

def row (pkg : Json) (terms : List String) (parseable color : Bool) : String := Id.run do
  let name := strip (pkg.text "name")
  let description := strip (pkg.text "description")
  let authors := (pkg.get "maintainers").items.map fun m => strip (m.text "username")
  let publisher := strip ((pkg.get "publisher").text "username")
  let date := if (pkg.text "date").isEmpty then "prehistoric" else ((pkg.text "date").take 10).toString
  let keys := keywords (pkg.get "keywords")
  let version := pkg.text "version" "undefined"
  if parseable then
    let cols := [name, description, date, pkg.text "version"].filter (!·.isEmpty)
    return String.intercalate "\t" ((cols ++ [String.intercalate "," keys]).map (·.replace "\t" " ")) ++ "\n"
  let blue := paint color "34" "39"
  let cyan := paint color "36" "39"
  let mark := fun s => if color then terms.foldl highlight s else s
  let title := if terms.contains name then cyan name else blue (mark name)
  let desc := if description.isEmpty then "" else mark description ++ "\n"
  let byline := if publisher.isEmpty then paint color "33" "39" "???" else blue publisher
  let line := s!"Version {blue version} published {blue date} by {byline}\n"
  let tags := String.intercalate " " (keys.map fun k => if terms.contains k then cyan k else k)
  let tail := if tags.isEmpty then "" else "Keywords: " ++ tags ++ "\n"
  return title ++ "\n" ++ desc ++ line ++ "Maintainers: " ++ String.intercalate " " authors ++ "\n" ++
    tail ++ blue ("https://npm.im/" ++ name) ++ "\n\n"

def output (cfg : Layers) (args : List String) (packages : List Json) : String := Id.run do
  if cfg.flag "json" then
    if packages.isEmpty then return "\n[]\n\n"
    return "[\n\n" ++ String.intercalate "\n\n,\n\n" (packages.map fun j => j.render) ++ "\n]\n\n"
  let parseable := cfg.flag "parseable"
  if !parseable && packages.isEmpty then
    return "No matches found for " ++ String.intercalate " " (args.map Json.quote) ++ "\n"
  let sorted := (terms args).mergeSort (fun a b => Utf16.length a <= Utf16.length b)
  return String.join (packages.map fun pkg => row pkg sorted parseable (cfg.string "color" == "always"))

def run (loaded : Loaded) (args : List String) : IO Result := do
  let cfg := loaded.config
  if (terms args).isEmpty then return commandError cfg "" "search must be called with arguments"
  let cl ← match ← HttpClient.client loaded "search" with
    | .error e => return commandError cfg e.code e.message
    | .ok client => pure client
  let req : Registry.Http.Request :=
    {url := Registry.Http.joinUrl (cfg.string "registry") (endpoint cfg args)}
  let response ← match RegistryError.check cfg req (← cl.fetch req) with
    | .error e => return e
    | .ok r => pure r
  let notices := RegistryError.notice cfg response
  let doc ← match HttpClient.jsonBody cfg response with
    | .error err => return {err with stderr := notices ++ err.stderr}
    | .ok data => pure data
  match Registry.Search.select cfg doc with
  | .error message =>
    let err := commandError cfg "" message
    return {err with stderr := notices ++ err.stderr}
  | .ok packages => return {stdout := output cfg args packages, stderr := notices}

end Vnpm.SearchCommand
