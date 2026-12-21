import Vnpm.Archive.GitTree
import Vnpm.Package.GitModule

namespace Vnpm.Archive.GitModules

open Package.GitSource Package.GitModule GitTree

structure Link where
  path : String
  hash : Package.GitSource.Id

def link (line : String) : Option Link := do
  let header := (line.takeWhile (· != '\t')).toString
  let ["160000", "commit", hash, "-"] := (header.splitOn " ").filter (!·.isEmpty) | none
  let path := (line.drop (header.length + 1)).toString
  guard (supported path)
  return ⟨path, ← id? hash⟩

structure Layout where
  regular : Array Blob
  links : Array Link

/-- Keep ordinary trees on the same parser. A gitlink can only produce
    another repository request, never bytes interpreted as a file. -/
def layout (data : String) : Except String Layout := do
  if !data.isEmpty && !data.endsWith "\x00" then throw "Truncated Git tree"
  let mut ordinary := #[]
  let mut links := #[]
  for row in (data.splitOn "\x00").dropLast do
    if row.startsWith "160000 " then
      let some item := link row | throw "Invalid gitlink"
      links := links.push item
    else ordinary := ordinary.push (row ++ "\x00")
  return ⟨← records "" (String.join ordinary.toList), links⟩

def select (subdir mount : String) (pack : Bool) (b : Blob) : Option Blob := do
  let name ← relative subdir (Graph.Location.join mount b.name)
  guard (pack || name == "package.json")
  return {b with name}

structure Child where
  origin : Origin
  mount : String
  commit : Package.GitSource.Id

def plan (origin : Origin) (mount : String) (urls : Mapping) (item : Link) : Option Child := do
  let dest := Graph.Location.join mount item.path
  guard (supported dest)
  let url ← urls[item.path]?
  return ⟨← resolve origin url, dest, item.hash⟩

structure Balance where
  bytes : Nat
  modules : Nat
  deriving BEq, Repr

def Balance.reserve (left : Balance) (bytes modules : Nat) : Option Balance :=
  if bytes ≤ left.bytes && modules ≤ left.modules then
    some ⟨left.bytes - bytes, left.modules - modules⟩
  else none

structure Bundle where
  balance : Balance
  paths : Array String := #[]
  blobs : Array Blob := #[]
  files : Files := {}

def append (prior : Bundle) (entries : Array Blob) (payload : Files) :
    Except String Bundle := do
  let mut files := prior.files
  for b in entries do
    if files.contains b.name then throw "Duplicate submodule path"
    let some bytes := payload[b.name]? | throw "Missing submodule blob"
    files := files.insert b.name bytes
  return {prior with blobs := prior.blobs ++ entries, files}

end Vnpm.Archive.GitModules
