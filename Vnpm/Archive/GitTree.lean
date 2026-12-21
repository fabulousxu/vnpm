import Vnpm.Package.GitSource
import Vnpm.Archive.Packlist
import Vnpm.Archive.Pack
import Vnpm.Data.Utf8

namespace Vnpm.Archive.GitTree

open Package.GitSource

structure Blob where
  name : String
  hash : Package.GitSource.Id
  size : Nat
  mode : Nat
  deriving Repr

def contained (name : String) : Bool :=
  safePath (name.splitOn "/") && !(name.splitOn "/").any (fun s => s.toLower == ".git")

def relative (subdir name : String) : Option String := do
  let path ← if subdir.isEmpty then some name
    else if name.startsWith (subdir ++ "/") then some (name.drop (subdir.length + 1)).toString
    else none
  guard (contained path)
  return path

/-- Decode the NUL-terminated records of ls-tree -rlz. Ignore symlinks,
    including symlinked manifests. A gitlink needs separate source policy. -/
def record (subdir line : String) : Except String (Option Blob) := do
  let header := line.takeWhile (· != '\t')
  if header.utf8ByteSize == line.utf8ByteSize then throw "missing Git tree path"
  let name := (line.drop (header.toString.length + 1)).toString
  let some name := relative subdir name | return none
  let [mode, kind, hash, size] := (header.toString.splitOn " ").filter (!·.isEmpty) |
    throw "invalid Git tree record"
  if mode == "160000" then throw "Git submodules are not supported"
  if mode == "120000" then return none
  if kind != "blob" || !(["100644", "100755"].contains mode) then throw "unsupported Git tree entry"
  let some oid := id? hash | throw "invalid Git object ID"
  let some n := size.toNat? | throw "invalid Git object length"
  return some ⟨name, oid, n, if mode == "100755" then 0o755 else 0o644⟩

def records (subdir text : String) : Except String (Array Blob) := do
  if !text.isEmpty && !text.endsWith "\x00" then throw "truncated Git tree"
  let mut blobs := #[]
  for row in (text.splitOn "\x00").dropLast do
    if let some b ← record subdir row then blobs := blobs.push b
  return blobs

def Blob.header (b : Blob) : ByteArray := s!"{b.hash.text} blob {b.size}\n".toUTF8

def Blob.endPos (b : Blob) (pos : Nat) : Nat := pos + b.header.size + b.size + 1

def batchSize (blobs : Array Blob) := blobs.foldl (fun pos b => b.endPos pos) 0

/-- Match every object ID, type, length and LF delimiter. A path is never
    interpolated into a revision expression or cat-file command. -/
def Blob.read (b : Blob) (data : ByteArray) (pos : Nat) : Option ByteArray := do
  let start := pos + b.header.size
  guard (b.endPos pos ≤ data.size)
  guard (data.extract pos start == b.header && data[start + b.size]? == some 10)
  return data.extract start (start + b.size)

abbrev Files := Std.HashMap String ByteArray

def decode (blobs : Array Blob) (data : ByteArray) : Except String Files := do
  if data.size != batchSize blobs then throw "invalid Git batch size"
  let mut out : Files := {}
  let mut pos := 0
  for b in blobs do
    let some bytes := b.read data pos | throw "unexpected Git batch result"
    if out.contains b.name then throw "duplicate Git path"
    out := out.insert b.name bytes
    pos := b.endPos pos
  return out

/-- Files selected for packaging have no dependency on how the source
    was fetched. A tar member has no verified Git object ID. -/
structure Item where
  name : String
  mode : Nat
  deriving Repr

def Blob.item (b : Blob) : Item := ⟨b.name, b.mode⟩

def inventory (blobs : Array Item) (files : Files) (workspaces : Bool) : Packlist.Inventory := Id.run do
  let mut result : Packlist.Inventory := {}
  let mut dirs : Std.HashSet String := {}
  for b in blobs do
    let parts := b.name.splitOn "/"
    if (parts.headD "").toLower == "node_modules" || b.name.contains '*' then continue
    let mut path := ""
    for part in parts.dropLast do
      path := Graph.Location.join path part
      if dirs.contains path then continue
      dirs := dirs.insert path
      result := {result with dirs := result.dirs.push path}
    result := {result with files := result.files.push b.name}
    let base := parts.getLast?.getD ""
    if base == ".gitignore" || base == ".npmignore" ||
        (workspaces && !path.isEmpty && base == "package.json") then
      if let some bytes := files[b.name]? then
        result := {result with ignores := result.ignores.insert b.name (Utf8.decode bytes)}
  return result

def prepare (doc : Package.Document) (pkg : Json) (blobs : Array Item) (files : Files)
    (opts : Packlist.Options := {}) : Except String (Array Entry × List (String × String)) := do
  let ws := pkg.get "workspaces"
  let workspaces := !ws.items.isEmpty || !(ws.get "packages").items.isEmpty
  let selected ← Packlist.choose (inventory blobs files workspaces) pkg opts
  let index := Std.HashMap.ofList (blobs.toList.map fun b => (b.name, b))
  let mut out := #[]
  for name in selected.files do
    let some b := index[name]? | throw "missing packed Git object"
    let some bytes := files[name]? | throw "missing Git blob"
    let bytes := if name == "package.json" then Pack.stripManifest doc else bytes
    out := out.push (← Pack.member pkg name b.mode bytes)
  return (out, selected.warnings)

end Vnpm.Archive.GitTree
