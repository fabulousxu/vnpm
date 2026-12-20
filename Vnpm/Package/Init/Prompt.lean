import Vnpm.Package.Init.Metadata
import Vnpm.Package.License

namespace Vnpm.Package.Init.Prompt

open Update

def introduction :=
  "This utility will walk you through creating a package.json file.\n" ++
  "It only covers the most common items, and tries to guess sensible defaults.\n\n" ++
  "See `npm help init` for definitive documentation on these fields and exactly what they do.\n\n" ++
  "Use `npm install <pkg>` afterwards to install a package and save it as a dependency in the package.json file.\n\n" ++
  "Press ^C at any time to quit.\n"

structure Question where
  key : String
  label : String
  fallback : String := ""
  deriving Repr, BEq

def Question.prompt (q : Question) : String :=
  q.label ++ " " ++ (if q.fallback.isEmpty then "" else "(" ++ q.fallback ++ ") ")

def questions (pkg draft : Json) : List Question := Id.run do
  let mut qs : List Question := [⟨"name", "package name:", draft.text "name"⟩,
    ⟨"version", "version:", draft.text "version"⟩]
  if !truthy (pkg.get "description") then qs := qs ++ [⟨"description", "description:", ""⟩]
  if !truthy (pkg.get "main") then qs := qs ++ [⟨"main", "entry point:", draft.text "main"⟩]
  if !truthy (pkg.get "scripts") then
    let test := (draft.get "scripts").text "test"
    qs := qs ++ [⟨"test", "test command:", if test == noTest then "" else test⟩]
  if !truthy (pkg.get "repository") then
    qs := qs ++ [⟨"repository", "git repository:", draft.text "repository"⟩]
  if !truthy (pkg.get "keywords") then qs := qs ++ [⟨"keywords", "keywords:", ""⟩]
  return qs ++ [⟨"author", "author:", draft.text "author"⟩, ⟨"license", "license:", draft.text "license"⟩,
    ⟨"type", "type:", draft.text "type"⟩]

def Question.validate (q : Question) (answer : String) : Except String String := do
  let value := if answer.isEmpty then q.fallback else answer
  match q.key with
  | "name" =>
    if !Name.validNew value then
      let problems := Name.errors value ++ Name.warnings value
      throw ("Sorry, " ++ String.intercalate " and " problems ++ ".")
  | "version" =>
    if (SemVer.valid value).isNone then throw ("Invalid version: \"" ++ value ++ "\"")
  | "license" =>
    if !value.isEmpty && !License.valid value then
      throw "License should be a valid SPDX license expression"
  | _ => pure ()
  return value

def answer (pkg draft : Json) (answers : List (String × String)) : Json := Id.run do
  let mut out := draft
  -- Prompts for author and license can insert keys just before type and private.
  for k in ["author", "license", "type", "private"] do
    if (pkg.get? k).isNone then out := out.erase k
  for (k, value) in answers do
    match k with
    | "test" =>
      out := out.set "scripts" (.obj [("test", .str (if value.isEmpty then noTest else value))])
    | "keywords" =>
      if value.isEmpty then out := out.erase k
      else
        let words := (value.split (fun (c : Char) => SemVer.whitespace c || c == ',')).toStringList
        out := out.set k (.arr ((words.filter (!·.isEmpty)).map Json.str))
    | "author" | "license" =>
      if value.isEmpty then out := out.erase k
      else out := out.set k (.str value)
    | _ => out := out.set k (.str value)
  if let some value := draft.get? "private" then out := out.setIfMissing "private" value
  return out

def fieldOrder := ["name", "version", "private", "description", "keywords", "homepage", "bugs",
  "repository", "funding", "license", "author", "maintainers", "contributors", "type", "imports",
  "exports", "main", "browser", "types", "bin", "man", "directories", "files", "workspaces",
  "scripts", "config", "dependencies", "devDependencies", "peerDependencies", "peerDependenciesMeta",
  "optionalDependencies", "bundledDependencies", "bundleDependencies", "engines", "os", "cpu",
  "publishConfig", "devEngines", "licenses", "overrides"]

def ordered (pkg : Json) : Json :=
  let known := fieldOrder.filterMap fun k => (pkg.get? k).map (k, ·)
  Json.object (known ++ pkg.fields.filter (!fieldOrder.contains ·.1))

def confirm : Question := ⟨"confirm", "Is this OK?", "yes"⟩

def save? (pkg : Json) (response : Option String) : Option Json := do
  let value ← response
  guard (value.toLower.startsWith "y")
  return ordered pkg

end Vnpm.Package.Init.Prompt
