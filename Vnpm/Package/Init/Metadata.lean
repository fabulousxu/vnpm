import Vnpm.Package.Init.Template

namespace Vnpm.Package.Init

open Update

def description (text : String) : String :=
  let lines := (SemVer.trim text).splitOn "\n"
  let content := lines.dropWhile fun line =>
    let line := SemVer.trim line
    line.isEmpty || line.startsWith "#"
  SemVer.trim (String.intercalate " " (content.takeWhile (fun s => !(SemVer.trim s).isEmpty)))

def includeStrings (values : List Json) : List Json :=
  values.filter (·.string?.any (!·.isEmpty))

def splitKeywords (text : String) : List Json := Id.run do
  let mut out := []
  let first :: rest := text.splitOn "," | return []
  let mut last := first
  for word in rest do
    if word.toList.head?.any SemVer.whitespace then
      out := Json.str last :: out
      last := (word.dropWhile SemVer.whitespace).toString
    else last := last ++ "," ++ word
  return (Json.str last :: out).reverse

def inBrackets (text : String) (left right : Char) : Option String := do
  let rest := ((text.dropWhile (· != left)).drop 1).toString
  let part := (rest.takeWhile (· != right)).toString
  guard (!part.isEmpty && rest.length > part.length)
  return part

def parsePerson (item : Json) : Json := Id.run do
  let text := match item with
    | .str s => s
    | _ => authorString (item.setIfMissing "name" (.str ""))
  let name := SemVer.trim (text.takeWhile (fun c => c != '(' && c != '<')).toString
  let mut result := Json.obj []
  if !name.isEmpty then result := result.set "name" (.str name)
  if let some email := inBrackets text '<' '>' then result := result.set "email" (.str email)
  if let some url := inBrackets text '(' ')' then result := result.set "url" (.str url)
  return result

def people (data : Json) : Json := Id.run do
  let mut out := data
  if truthy (data.get "author") then
    out := out.set "author" (.str (authorString (parsePerson (data.get "author"))))
  for k in ["maintainers", "contributors"] do
    if let .arr items := data.get k then out := out.set k (.arr (items.map parsePerson))
  return out

def bugsUrl (repo : Hosted.Repo) : Option String :=
  let url := "https://" ++ repo.host ++ "/" ++ repo.project
  match repo.provider with
  | "sourcehut" => none
  | "gist" => some url
  | _ => some (url ++ "/issues")

def docsUrl (repo : Hosted.Repo) : String :=
  let url := "https://" ++ repo.host ++ "/" ++ repo.project
  let branch := Uri.escape (repo.ref.dropPrefix "#").toString "\"#$%&+,/:;<=>?@[\\]^`{|}"
  let extra := if branch.isEmpty then "" else "/" ++ branch
  if repo.provider == "gist" then url ++ extra else
    let tree := if repo.provider == "bitbucket" then "/src" else "/tree"
    url ++ (if branch.isEmpty then "" else tree ++ extra) ++ "#readme"

private def email (text : String) : Bool :=
  text.contains '@' && (text.dropWhile (· != '@')).contains '.'

def bugs? (raw : Json) : Option Json := Id.run do
  let mut out := Json.obj []
  if let .str text := raw then
    if email text then out := out.set "email" raw
    else if (Config.url? text).isSome then out := out.set "url" raw
  else
    let alias := raw.fields.reverse.find? (fun p => ["web", "name"].contains p.1)
    let addr := (alias.map Prod.snd).getD (raw.get "url")
    if let .str url := addr then
      if (Config.url? url).isSome then out := out.set "url" addr
    if email (raw.text "email") then out := out.set "email" (raw.get "email")
  return if out.fields.isEmpty then none else some out

def bundleMissing (data : Json) : Json := Id.run do
  let .arr values := data.get "bundleDependencies" | return data
  let values := includeStrings values
  let mut out := data.set "bundleDependencies" (.arr values)
  let mut deps := data.get "dependencies" (.obj [])
  for value in values do
    if let .str name := value then deps := deps.setIfMissing name (.str "*")
  if !values.isEmpty then out := out.set "dependencies" deps
  return out

def metadata (pkg : Json) (readme : String) : Json := Id.run do
  let mut out := pkg
  if truthy (out.get "description") && (out.get "description").string?.isNone then
    out := out.erase "description"
  if !(truthy (out.get "description")) && !readme.isEmpty && readme != "ERROR: No README data found!" then
    out := out.set "description" (.str (description readme))
  if truthy (out.get "modules") then out := out.erase "modules"
  if truthy (out.get "files") then
    match out.get "files" with
    | .arr values => out := out.set "files" (.arr (includeStrings values))
    | _ => out := out.erase "files"
  if !(out.text "man").isEmpty then out := out.set "man" (.arr [out.get "man"])
  let repo := Hosted.parse? ((out.get "repository").text "url")
  if truthy (out.get "bugs") then out := out.assign "bugs" (bugs? (out.get "bugs"))
  else if let some url := repo.bind bugsUrl then out := out.set "bugs" (.obj [("url", .str url)])
  match out.get "keywords" with
  | .str s => out := out.set "keywords" (.arr (includeStrings (splitKeywords s)))
  | .arr values => out := out.set "keywords" (.arr (includeStrings values))
  | v => if truthy v then out := out.erase "keywords"
  out := bundleMissing out
  if truthy (out.get "homepage") then
    match out.get "homepage" with
    | .str s => if (Config.url? s).isNone then out := out.set "homepage" (.str ("http://" ++ s))
    | _ => out := out.erase "homepage"
  else if let some host := repo then out := out.set "homepage" (.str (docsUrl host))
  return people out

def declarations (main : String) : String :=
  let path := String.intercalate "/" (Config.Path.components main)
  let name := (path.splitOn "/").getLast?.getD ""
  let ext := (name.splitOn ".").getLast?.getD ""
  let stem := if name.length > ext.length + 1 then (path.dropEnd (ext.length + 1)).toString else path
  "./" ++ stem ++ ".d.ts"

def gyp (entries : List String) (data : Json) : Json :=
  let scripts := data.get "scripts"
  if truthy (scripts.get "install") || truthy (scripts.get "preinstall") ||
      (data.get "gypfile" matches .bool false) ||
      !entries.any (fun f => !f.startsWith "." && f.endsWith ".gyp") then data
  else (data.set "scripts" (scripts.set "install" (.str "node-gyp rebuild"))).set "gypfile" (.bool true)

def finish (fs : Facts) (data : Json) (hasDts : Bool) : Except String Json := do
  let mut out := Fix.fixBin (gyp fs.entries data)
  let .str main := data.get "main" | throw "The \"main\" attribute must be of type string."
  if hasDts && (data.get? "types").isNone && (data.get? "typings").isNone then
    out := out.set "types" (.str (declarations main))
  let name ← Fix.fixName (out.get "name")
  let version ← Fix.fixVersion (out.get "version")
  out := Fix.normalize out name version
  let readme := if (out.text "readme").isEmpty then fs.readme else out.text "readme"
  out := metadata out readme
  for key in ["readme", "readmeFilename", "_id", "gitHead"] do out := out.erase key
  if !truthy (out.get "repository") then out := out.erase "repository"
  out := Normalize.dedupe out
  if (out.get "dependencies").fields.isEmpty then out := out.erase "dependencies"
  return out

end Vnpm.Package.Init
