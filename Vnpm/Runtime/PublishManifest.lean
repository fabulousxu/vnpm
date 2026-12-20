import Vnpm.Package.PublishManifest
import Vnpm.Runtime.PackageFacts
import Vnpm.Archive.Tar
import Vnpm.Data.Utf8

namespace Vnpm.Runtime.Publishing

open Config Package Package.PublishManifest System

def kind (p : FilePath) : IO (Option IO.FS.FileType) := do
  match ← p.symlinkMetadata.toBaseIO with
  | .ok m => return some m.type
  | .error (.noFileOrDirectory ..) | .error (.inappropriateType ..) => return none
  | .error e => throw e

/-- Read metadata only through real directories and regular files. In
    particular a README link must not turn an unrelated file into a
    registry description or an attachment. -/
def regular (root : FilePath) (rel : String) : IO (Option String) := do
  unless Vnpm.Archive.safePath (rel.splitOn "/") do return none
  let mut dir := root
  for part in (rel.splitOn "/").dropLast do
    dir := dir / part
    if (← kind dir) != some .dir then return none
  let file := root / rel
  if (← kind file) != some .file then return none
  return some (Utf8.decode (← IO.FS.readBinFile file))

def refName (ref : String) : Bool :=
  ref.startsWith "refs/" && Vnpm.Archive.safePath (ref.splitOn "/")

def packed (ref raw : String) : Option String := do
  for line in raw.splitOn "\n" do
    let id := (line.take 40).toString
    if id.length != 40 || !id.toList.all (fun c => c.isDigit || ('a' ≤ c && c ≤ 'f')) then continue
    if (line.drop 40).startsWith " " && SemVer.trim (line.drop 41).toString == ref then return id
  none

def gitHead (root : FilePath) : IO (Option String) := do
  for path in Path.ancestors root.toString do
    let git := FilePath.mk path / ".git"
    let some ty ← kind git | continue
    if ty != .dir then return none
    let some head ← regular git "HEAD" | return none
    if !head.startsWith "ref: " then return (some (SemVer.trim head)).filter (!·.isEmpty)
    let ref := SemVer.trim (head.drop 5).toString
    if !refName ref then return none
    if let some value ← regular git ref then
      let result := SemVer.trim (value.dropPrefix "ref: ").toString
      if !result.isEmpty then return some result
    return (← regular git "packed-refs").bind (packed ref)
  return none

def readmeFile (root : FilePath) (files : List String) : IO (Option (String × String)) := do
  let mut fallback := none
  for name in files.reverse do
    let n := name.toLower
    if n != "readme" && !n.startsWith "readme." then continue
    let ext := (n.splitOn ".").getLast?.getD ""
    let preferred := n.contains '.' && ext.toList.isSublist "markdown".toList
    if !preferred && !name.endsWith "README" then continue
    let some text ← regular root name | continue
    if preferred then return some (name,text)
    fallback := some (name,text)
  return fallback

def manualFiles (root : FilePath) (rel : String) : Nat → IO (List String)
  | 0 => throw (IO.userError "Manual directory nesting limit exceeded")
  | n+1 => do
    let mut here := #[]
    let mut children := #[]
    for name in (← namesIfPresent (root / rel)).reverse do
      if name.startsWith "." || !Vnpm.Archive.safePart name then continue
      let child := rel ++ "/" ++ name
      let ty ← kind (root / child)
      if ty == some .dir then children := children.push child
      if (name.takeEnd 2).startsWith "." && name.toList.getLast?.any Char.isDigit then
        here := here.push child
    for dir in children do
      here := here ++ (← manualFiles root dir n).toArray
    return here.toList

def checkedDir (root : FilePath) (rel : String) : IO Bool := do
  if !Vnpm.Archive.safePath (rel.splitOn "/") then return false
  let mut dir := root
  for part in rel.splitOn "/" do
    dir := dir / part
    if (← kind dir) != some .dir then return false
  return true

def hasDeclarations (root : FilePath) (decl : String) : IO Bool := do
  unless Vnpm.Archive.safePath (decl.splitOn "/") do return false
  let mut parent := root
  for part in (decl.splitOn "/").dropLast do
    parent := parent / part
    if (← kind parent) != some .dir then return false
  return (← kind (root / decl)) == some .file

def facts (root : FilePath) (pkg : Json) : IO Facts := do
  let files ← listNames root
  let authors ← if Update.truthy (pkg.get "contributors") then pure none else regular root "AUTHORS"
  let readme ← if Update.truthy (pkg.get "readme") then pure none else readmeFile root files
  let dirs := pkg.get "directories"
  let man := unixPath (dirs.text "man")
  let manuals ← if !Update.truthy (pkg.get "man") && (← checkedDir root man) then
    manualFiles root man 512 else pure []
  let bin ← if (← checkedDir root (unixPath (dirs.text "bin"))) then discoveredBins root.toString pkg else pure none
  let gitHead ← if Update.truthy (pkg.get "gitHead") then pure none else gitHead root
  let entry := (main pkg).toOption.getD ""
  let decl := (Init.declarations entry).dropPrefix "./" |>.toString
  let declarations ← hasDeclarations root decl
  return {files,authors,readme,manuals,bin,gitHead,declarations}

structure Prepared where
  manifest : Json
  corrections : List String

abbrev Run := ExceptT String (StateT (Array String) IO)

def checkBins (root : FilePath) (pkg : Json) : Run Unit := do
  for (_,v) in (pkg.get "bin").fields do
    if let some path := v.string? then
      if !(← (root / path).pathExists) then
        modify (·.push (Fix.ident pkg ++ " No bin file found at " ++ path))

def take {α} : Except String α → Run α
  | .ok v => pure v
  | .error e => throw e

def prepare (root : FilePath) (raw : Json) (builtins : List String) : Run Prepared := do
  if !Update.truthy raw then throw "Can not normalize without content"
  let input := Fix.fixBin raw
  checkBins root input
  let name ← take (Fix.fixName (input.get "name"))
  if builtins.contains name then
    modify (·.push (Fix.ident input ++ " Package name \"" ++ name ++ "\" conflicts with a Node.js built-in module name"))
  let version ← take (Fix.fixVersion (input.get "version"))
  let fixed := Fix.normalize input name version
  let data ← take (discover fixed (← facts root fixed))
  checkBins root data
  return ⟨← take (finish data),corrections raw name version⟩

def inspect (path : String) (raw : Json) (builtins : List String) :=
  (prepare (FilePath.mk path) raw builtins).run.run #[]

end Vnpm.Runtime.Publishing
