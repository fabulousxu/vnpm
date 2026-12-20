import Vnpm.Archive.Tar
import Vnpm.Data.Collate
import Vnpm.Data.Inspect

namespace Vnpm.Archive.Contents

/-- libnpmpack forms the output component from the *whole* name and version.
    Never use the display filename as a filesystem path. -/
def flatten (c : Char) : Char :=
  if c == '/' || c == '\\' then '-' else c

def outputName (name version : String) : String :=
  (((name ++ "-" ++ version).dropPrefix "@").toString.map flatten) ++ ".tgz"

def destination (name version : String) : Except String Path :=
  let parts := [outputName name version]
  if h : safePath parts then .ok ⟨parts, h⟩ else .error "invalid package filename"

def replaceFirst (input key replacement : String) : String :=
  match input.splitOn key with
  | first :: next :: rest => first ++ replacement ++ String.intercalate key (next :: rest)
  | _ => input

def filename (name version : String) :=
  replaceFirst (replaceFirst name "@" "") "/" "-" ++ "-" ++ version ++ ".tgz"

def bundle? (name : String) : Option String := do
  let some rest := name.dropPrefix? "package/node_modules/" | none
  let first :: more := rest.toString.splitOn "/" | none
  guard !first.isEmpty
  if first.startsWith "@" && first.length > 1 then
    if let second :: _ := more then
      if !second.isEmpty then return first ++ "/" ++ second
  return first

structure File where
  path : String
  size : Nat
  mode : Nat
  deriving Repr, BEq

def file (h : Tar.Header) : File :=
  ⟨(h.name.dropPrefix "package/").toString, h.size, h.mode⟩

def File.json (f : File) : Json :=
  .obj [("path",.str f.path), ("size",.num f.size), ("mode",.num f.mode)]

structure Key where
  lower : Bool
  primary : List Nat
  secondary : List Bool

private def digits (p : Array Nat) (n : Array Nat) : Array Nat :=
  if n.isEmpty then p else
    let significant := n.toList.dropWhile (· == 0)
    (p.push '0'.toNat |>.push significant.length) ++ significant.toArray

/-- Numeric runs compare by significant length and digits, never via a
    floating-point conversion. Case only breaks ties within the two groups. -/
def key (s : String) : Key := Id.run do
  let mut p := #[]
  let mut c := #[]
  let mut n := #[]
  for ch in s.toList do
    if ch.isDigit then
      if n.isEmpty then c := c.push false
      n := n.push (ch.toNat - '0'.toNat)
    else
      p := (digits p n).push (Collate.weight ch).toNat
      n := #[]
      c := c.push ch.isUpper
  return ⟨s.toList.head?.any Char.isLower, (digits p n).toList, c.toList⟩

def le (a b : Key) : Bool :=
  if a.lower != b.lower then !a.lower
  else if a.primary != b.primary then a.primary.lex b.primary
  else !b.secondary.lex a.secondary

def sorted (files : List File) : List File :=
  (((files.map fun f => (key f.path, f)).mergeSort fun a b => le a.1 b.1)).map Prod.snd

def total (files : List File) := files.foldl (fun n f => n + f.size) 0

structure Report where
  id : String
  name : String
  version : String
  rawVersion : Json
  size : Nat
  unpackedSize : Nat
  shasum : String
  integrity : String
  filename : String
  files : List File
  entryCount : Nat
  bundled : List String
  deriving Repr, BEq

def report (pkg : Json) (size : Nat) (sha1 sri : String) (headers : List Tar.Header) : Report :=
  let name := pkg.text "name"
  let version := Inspect.asString (pkg.get "version")
  let id := pkg.text "_id"
  let files := headers.map file
  {id := if id.isEmpty then name ++ "@" ++ version else id
   name, version, rawVersion := pkg.get "version", size, unpackedSize := total files
   shasum := sha1, integrity := sri, filename := filename name version
   files := sorted files, entryCount := headers.length
   bundled := (headers.filterMap fun h => bundle? h.name).eraseDups}

def Report.json (r : Report) : Json :=
  .obj [("id",.str r.id), ("name",.str r.name), ("version",r.rawVersion),
    ("size",.num r.size), ("unpackedSize",.num r.unpackedSize),
    ("shasum",.str r.shasum), ("integrity",.str r.integrity), ("filename",.str r.filename),
    ("files",.arr (r.files.map File.json)), ("entryCount",.num r.entryCount),
    ("bundled",.arr (r.bundled.map Json.str))]

/-- Listing is metadata only. Link entries contribute to counts but can
    never become paths in the extraction view. -/
def headers (bytes : ByteArray) : Except String (List Tar.Header) := do
  let all ← Tar.fold bytes #[] fun acc h _ => .ok (acc.push h)
  return all.toList

end Vnpm.Archive.Contents
