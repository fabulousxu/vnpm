import Vnpm.Package.Normalize
import Vnpm.Package.Spec

namespace Vnpm.Package.Init

open Config Update

structure Facts where
  basename : String
  entries : List String := []
  bin : List String := []
  installed : List String := []
  gitConfig : String := ""
  readme : String := ""
  deriving Repr, BEq

def configValue (cfg : Layers) (key : String) : String :=
  let dotted := "init." ++ key
  let value := cfg.string dotted
  if !value.isEmpty && cfg.get dotted != cfg.read .defaults dotted then value
  else cfg.string ("init-" ++ key.replace "." "-")

def defaultName (raw scope : String) : String := Id.run do
  let stem := (raw.dropPrefix "node-").toString
  let stem := if stem.endsWith ".js" || stem.endsWith "-js" then (stem.dropEnd 3).toString else stem
  let mut out := ""
  let mut space := false
  for c in stem.toList do
    if SemVer.whitespace c then
      if !space then out := out.push '-'
      space := true
    else
      out := out.push c.toLower
      space := false
  if scope.isEmpty then return out
  let scope := if scope.startsWith "@" then scope else "@" ++ scope
  if let .ok r := Spec.parseRequest out then
    if r.scope?.isSome then return scope ++ "/" ++ ((r.name.getD "").splitOn "/")[1]?.getD ""
  return scope ++ "/" ++ out

def entryPoint (fs : Facts) : String :=
  let candidates := ["index.js", "main.js", fs.basename ++ ".js"]
  ((candidates.find? fs.entries.contains).or (fs.entries.find? (·.endsWith ".js"))).getD "index.js"

def directories (list : List String) : Option Json := Id.run do
  let mut fields := []
  for path in list do
    let key ← match path with
      | "example" | "examples" => pure "example"
      | "test" | "tests" => pure "test"
      | "doc" | "docs" => pure "doc"
      | "man" | "lib" => pure path
      | _ => continue
    fields := Json.put key (.str path) fields
  if fields.isEmpty then return none
  return some (.obj fields)

def noTest := "echo \"Error: no test specified\" && exit 1"

def testCommand (installed : List String) : String :=
  if installed.contains "mocha" then "mocha"
  else if installed.contains "expresso" then "expresso test"
  else if installed.contains "tap" then "tap test/*.js"
  else noTest

def origin (text : String) : String := Id.run do
  let lines := (text.replace "\r\n" "\n").splitOn "\n"
  let after := (lines.dropWhile (· != "[remote \"origin\"]")).tail
  for line in after.take 2 do
    let entry := line.trimAsciiStart.toString
    if entry.startsWith "url =" then
      let url := if entry.startsWith "url = " then (entry.drop 6).toString else line
      if url.startsWith "git@github.com:" then return "https://github.com/" ++ (url.drop 15).toString
      return url
  return ""

def person (name email url : String) : String :=
  name ++ (if email.isEmpty then "" else " <" ++ email ++ ">") ++
    (if url.isEmpty then "" else " (" ++ url ++ ")")

def authorString (author : Json) : String :=
  let email := author.text "email"
  let url := author.text "url"
  person (author.text "name" "undefined") (if email.isEmpty then author.text "mail" else email)
    (if url.isEmpty then author.text "web" else url)

def defaultAuthor (cfg : Layers) (pkg : Json) : String :=
  if Update.truthy (pkg.get "author") then
    (pkg.get "author").string?.getD (authorString (pkg.get "author"))
  else
    let name := configValue cfg "author.name"
    if name.isEmpty then ""
    else person name (configValue cfg "author.email") (configValue cfg "author.url")

def privacy (cfg : Layers) (pkg : Json) : Json :=
  match cfg.find "init-private" with
  | none | some (.defaults, _) => pkg
  | some (_, value) => pkg.setIfMissing "private" (.bool (value == .flag true))

def initial (pkg : Json) : Json :=
  if (SemVer.valid (pkg.text "version")).isSome then pkg else pkg.erase "version"

/-- Apply the stock template in prompt order. Existing keys keep their positions. -/
def template (cfg : Layers) (fs : Facts) (pkg : Json) : Except String Json := do
  let value := pkg.get "name"
  let .str raw := if truthy value then value else .str fs.basename |
    throw "rawName.replace is not a function"
  let mut out := pkg.set "name" (.str (defaultName raw (cfg.string "scope")))
  let version := configValue cfg "version"
  out := out.setIfMissing "version" (.str (if version.isEmpty then "1.0.0" else version))
  if !truthy (pkg.get "description") then out := out.set "description" (.str "")
  if !truthy (pkg.get "main") then out := out.set "main" (.str (entryPoint fs))
  if !truthy (pkg.get "bin") then
    if let some path := fs.bin.find? (·.endsWith ".js") then out := out.set "bin" (.str ("bin/" ++ path))
  if let some dirs := directories fs.entries then out := out.set "directories" dirs
  if !truthy (pkg.get "scripts") then
    out := out.set "scripts" (.obj [("test", .str (testCommand fs.installed))])
  if !truthy (pkg.get "repository") then out := out.set "repository" (.str (origin fs.gitConfig))
  if !truthy (pkg.get "keywords") then out := out.set "keywords" (.str "")
  let author := defaultAuthor cfg pkg
  if !author.isEmpty then out := out.set "author" (.str author)
  else out := out.erase "author"
  if !truthy (pkg.get "license") then
    let license := configValue cfg "license"
    if !license.isEmpty then out := out.set "license" (.str license)
    else out := out.erase "license"
  if !truthy (pkg.get "type") then
    let kind := configValue cfg "type"
    out := out.set "type" (.str (if kind.isEmpty then "commonjs" else kind))
  return privacy cfg out

end Vnpm.Package.Init
