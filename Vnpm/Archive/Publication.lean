import Vnpm.Archive.Tar
import Vnpm.Data.Utf8
import Vnpm.Package.PublishManifest
import Vnpm.Registry.Publish

namespace Vnpm.Archive.Publication

open Package Package.PublishManifest

/-- Only the validated paths produced by Tar.read participate. As for
    extraction, a later regular file replaces an earlier one. -/
def entry (entries : List Entry) (name : String) : Option Entry :=
  entries.reverse.find? fun e => !e.directory && e.path.text == name

def text (entries : List Entry) (name : String) : Option String :=
  (entry entries name).map (fun e => Utf8.decode e.bytes)

def raw (entries : List Entry) : Except String Json := do
  let some item := entry entries "package.json" | throw "package.json missing from archive"
  let some input := String.fromUTF8? item.bytes | throw "invalid package.json encoding"
  Json.parseFile input

def manifests (entries : List Entry) :=
  entries.filter fun e => !e.directory && e.path.text == "package.json"

def ambiguous : Spec.Error := ⟨"TAR_BAD_ARCHIVE","Expected exactly one package.json in published archive"⟩

def check (entries : List Entry) : Except Package.Spec.Error Unit :=
  if (manifests entries).length = 1 then do
    let pkg ← (raw entries).mapError (fun why => (⟨"TAR_BAD_ARCHIVE",why⟩ : Spec.Error))
    Registry.Publish.publishable pkg
  else .error ambiguous

def body (entries : List Entry) (release : Registry.Publish.Release) (opts : Registry.Publish.Options)
    (bytes : Registry.Publish.Payload) : Except Package.Spec.Error Json := do
  check entries
  Registry.Publish.body release opts bytes

def children (entries : List Entry) (dir : String) : List String :=
  let pre := if dir.isEmpty then "" else dir ++ "/"
  ((entries.filterMap fun e => do
    let rest ← e.path.text.dropPrefix? pre
    let name := (rest.toString.splitOn "/").headD ""
    guard (!name.isEmpty && !name.startsWith ".")
    return name).eraseDups.mergeSort).reverse

def directories (entries : List Entry) (dir : String) : Nat → List String
  | 0 => []
  | n+1 =>
    let files := (children entries dir).map (dir ++ "/" ++ ·)
    files ++ files.flatMap fun file =>
      if entries.any (fun e => e.path.text.startsWith (file ++ "/")) then directories entries file n
      else []

def readmeFile (entries : List Entry) (names : List String) : Option (String × String) := Id.run do
  let mut fallback := none
  for name in names do
    let n := name.toLower
    if n != "readme" && !n.startsWith "readme." then continue
    let ext := (n.splitOn ".").getLast?.getD ""
    let preferred := n.contains '.' && ext.toList.isSublist "markdown".toList
    if !preferred && !name.endsWith "README" then continue
    let some content := text entries name | continue
    if preferred then return some (name,content)
    fallback := some (name,content)
  return fallback

def facts (entries : List Entry) (pkg : Json) : Facts := Id.run do
  let files := children entries ""
  let dirs := pkg.get "directories"
  let bin := unixPath (dirs.text "bin")
  let bins := if !Update.truthy (pkg.get "bin") && safePath (bin.splitOn "/") then
      some (Json.object ((directories entries bin 512).map fun path =>
        ((path.splitOn "/").getLast?.getD path,Json.str path)))
    else none
  let man := unixPath (dirs.text "man")
  let manuals := if !Update.truthy (pkg.get "man") && safePath (man.splitOn "/") then
      (directories entries man 512).filter fun path =>
        (path.takeEnd 2).startsWith "." && path.toList.getLast?.any Char.isDigit
    else []
  let decl := (Init.declarations ((main pkg).toOption.getD "")).dropPrefix "./" |>.toString
  return {files,bin := bins,manuals,authors := text entries "AUTHORS",readme := readmeFile entries files,
          declarations := (entry entries decl).isSome}

def prepare (entries : List Entry) : Except String Json := do
  let pkg ← raw entries
  let discovered ← discover pkg (facts entries pkg)
  let name ← Fix.fixName (discovered.get "name")
  let version ← Fix.fixVersion (discovered.get "version")
  -- The on-disk prepare sequence constructs _id before normalizing
  -- name and version. Publication later replaces _id with the release id.
  let normalized ← finish discovered
  return (normalized.set "name" (.str name)).set "version" (.str version)

def warnings (entries : List Entry) (pkg : Json) : List String :=
  (pkg.get "bin").fields.filterMap fun (_,v) => do
    let path ← v.string?
    guard ((entry entries path).isNone)
    return Fix.ident pkg ++ " No bin file found at " ++ path

end Vnpm.Archive.Publication
