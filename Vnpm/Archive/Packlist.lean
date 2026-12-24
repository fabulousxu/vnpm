import Vnpm.Archive.Ignore
import Vnpm.Archive.PackageGlob
import Vnpm.Archive.Tar
import Vnpm.Data.Collate
import Vnpm.Graph.Location

namespace Vnpm.Archive.Packlist

open Ignore

structure Inventory where
  dirs : Array String := #[]
  files : Array String := #[]
  ignores : Std.HashMap String String := {}

structure Options where
  globalIgnore : String := ""
  inherited : List String := []
  bundled : Bool := false
  linked : Bool := false

def clean (entry : String) : String :=
  let s := if entry.startsWith "./" then entry.drop 2
    else if entry.startsWith "/" then entry.drop 1 else entry.toSlice
  (s.dropEndWhile (· == '/')).toString

def patches (pkg : Json) : List String := Id.run do
  let mut out := []
  for (_, raw) in (pkg.get "patchedDependencies").fields do
    let .str value := raw | continue
    let name := clean (value.replace "\\" "/")
    if safePath (name.splitOn "/") then out := name :: out
  return out.reverse

def required (pkg : Json) : List Rule :=
  let entries := [pkg.get "browser", pkg.get "main"] ++ (pkg.get "bin").fields.map Prod.snd
  ((entries.filterMap Json.string?).filter (!·.isEmpty)).filterMap fun s => rule ("!/" ++ s)

/-- npm-packlist first expands files[] against real package entries. A
    positive match on a directory includes its contents at that position in
    the ordered allow/deny list. Nonexistent names add no rules. -/
def fileRules (inv : Inventory) (entries : List Json) : Except String (List String) := do
  let mut rules := #["*"]
  for raw in entries do
    let .str value := raw | throw "entry.startsWith is not a function"
    let negative := value.startsWith "!"
    let pat := clean (value.dropWhile (· == '!')).toString
    if pat.isEmpty then continue
    let tests := PackageGlob.compile inv.dirs pat
    let mark := if negative then "/" else "!/"
    for name in inv.dirs do
      if PackageGlob.test tests name true then
        rules := rules.push (mark ++ name) |>.push (mark ++ name ++ "/**")
    for name in inv.files do
      if PackageGlob.test tests name false then rules := rules.push (mark ++ name)
  return rules.toList

structure Plan where
  root : Frame
  warnings : List (String × String)

def parent (path : String) : String := String.intercalate "/" (path.splitOn "/").dropLast

def excluded (pkg : Json) (opts : Options) := if opts.bundled then [] else patches pkg

def plan (inv : Inventory) (pkg : Json) (opts : Options) : Except String Plan := do
  let userRules := !opts.bundled || opts.linked
  let initial := if userRules then defaults ++ opts.inherited.flatMap parse ++ parse opts.globalIgnore else []
  let npm := inv.ignores[".npmignore"]?
  let git := inv.ignores[".gitignore"]?
  let mut warnings := []
  let mut rules := initial
  let mut fileEntries := []
  let files := pkg.get "files"
  if Package.Update.truthy files then
    let entries ← match files with
      | .arr entries => pure entries
      | .str text => pure (text.toList.map fun c => Json.str (String.singleton c))
      | _ => throw "files is not iterable"
    fileEntries ← fileRules inv entries
    rules := rules ++ fileEntries.filterMap rule
  else
    if userRules then
      if npm.isNone && git.isSome then
        warnings := [("gitignore-fallback", "No .npmignore file found, using .gitignore for file exclusion. Consider creating a .npmignore file to explicitly control published files.")]
      rules := rules ++ ignoreFile npm git
  let localPatches := excluded pkg opts
  for file in localPatches do
    if fileEntries.contains ("!/" ++ file) || fileEntries.contains ("!/" ++ parent file ++ "/**") then
      warnings := ("patched-dependencies",
        "excluding \"" ++ file ++ "\" from the package tarball: patch files in patchedDependencies must not be published") :: warnings
  let last := strict ++ required pkg ++ localPatches.filterMap (rule ∘ ("/" ++ ·))
  return ⟨⟨rules ++ last, true⟩, warnings.reverse⟩

abbrev Scopes := Std.HashMap String (List Frame)

/-- Inventory directories are in parent-before-child order, independent of
    the final pack order. Only directories reachable by walker rules inherit
    a frame. -/
def scopes (inv : Inventory) (root : Frame) : Scopes := Id.run do
  let mut out : Scopes := (∅ : Scopes).insert "" [root]
  for dir in inv.dirs do
    let some frames := out[parent dir]? | continue
    if !allows frames dir true then continue
    let exact := allows frames dir || allows frames (dir ++ "/")
    -- A workspace child walker lists package.json ahead of both ignore
    -- files. ignore-walk treats its text as rules and clears the latter.
    let packageRules := inv.ignores[dir ++ "/package.json"]?
    let npm := packageRules.orElse (fun _ => inv.ignores[dir ++ "/.npmignore"]?)
    let next := child npm inv.ignores[dir ++ "/.gitignore"]? exact
    out := out.insert dir (frames ++ [next])
  return out

def safeName (name : String) : Bool :=
  let parts := name.splitOn "/"
  safePath parts && !name.contains '*' && (parts.headD "").toLower != "node_modules" &&
    !parts.any fun part => [".git", ".npmrc"].contains part.toLower

def select (files : List String) (allowed : Scopes) (excluded : List String) : List String :=
  files.filter fun name =>
    safeName name && !excluded.contains name && allowed[parent name]?.any (allows · name)

def orderKey (name : String) : Collate.Key × Collate.Key × Collate.Key :=
  let base := (name.splitOn "/").getLast?.getD ""
  let ext := if (base.drop 1).contains '.' then "." ++ ((base.splitOn ".").getLast?.getD "") else ""
  (Collate.key ext.toLower, Collate.key base.toLower, Collate.key name)

def sort (files : List String) : List String :=
  let indexed := files.map fun name => (orderKey name, name)
  let sorted := indexed.mergeSort fun (a, _) (b, _) =>
    if a.1 != b.1 then Collate.le a.1 b.1
    else if a.2.1 != b.2.1 then Collate.le a.2.1 b.2.1
    else Collate.le a.2.2 b.2.2
  sorted.map Prod.snd

structure Selection where
  files : List String
  warnings : List (String × String)

/-- The walker disambiguates scoped path names when returning file specs. -/
def Selection.paths (s : Selection) : List String :=
  s.files.map fun name => if name.startsWith "@" then "./" ++ name else name

def choose (inv : Inventory) (pkg : Json) (opts : Options := {}) : Except String Selection := do
  let p ← plan inv pkg opts
  let entries := select inv.files.toList (scopes inv p.root) (excluded pkg opts)
  return ⟨sort entries, p.warnings⟩

end Vnpm.Archive.Packlist
