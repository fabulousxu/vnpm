import Vnpm.Archive.GitModules
import Vnpm.Archive.GitIdent
import Vnpm.Archive.GitLegacyEncoding
import Vnpm.Archive.GitAttributeRules

namespace Vnpm.Archive.GitAttributes

open GitModules GitTree

/-- Git resolves patterns and macros at the selected commit. Only these
    built-in attributes are requested, never an external filter driver. -/
structure Fields where
  text : String := "unspecified"
  crlf : String := "unspecified"
  eol : String := "unspecified"
  ident : Bool := false
  encoding : String := ""
  deriving Repr, BEq

def attributes := #["text","crlf","eol","ident","working-tree-encoding"]

def request (paths : Array String) : ByteArray :=
  (String.join (paths.toList.map (· ++ "\x00"))).toUTF8

/-- -z --stdin repeats the path even for an unspecified attribute.
    Check the path and attribute for every record before consuming it. -/
def take (path : String) : List String → Option (Fields × List String)
  | a :: "text" :: text :: b :: "crlf" :: crlf :: c :: "eol" :: eol :: rest =>
    if a == path && b == path && c == path then some ({text,crlf,eol},rest) else none
  | _ => none

def takeEncoding (path : String) : List String → Except String (String × List String)
  | actual :: "working-tree-encoding" :: value :: tail =>
    if actual != path then .error "Invalid Git encoding path"
    else if value == "set" then .error "true/false are no valid working-tree-encodings"
    else .ok (if value == "unset" || value == "unspecified" then "" else value,tail)
  | _ => .error "Missing Git encoding attribute"

def decodeFields (paths : Array String) (response : String) (withEncoding := false) :
    Except String (Array Fields) := do
  let mut remaining := response.splitOn "\x00"
  let mut out := #[]
  for path in paths do
    let some (fields,rest) := take path remaining | throw "Invalid Git attribute record"
    let name :: "ident" :: ident :: tail := rest | throw "Missing Git ident attribute"
    unless name == path do throw "Invalid Git ident path"
    let (encoding,rest) ← if withEncoding then takeEncoding path tail else pure ("",tail)
    out := out.push {fields with ident := ident == "set",encoding}
    remaining := rest
  unless remaining == [""] do throw "Unexpected trailing Git attributes"
  return out

inductive Mode where
  | keep | automatic | force
  deriving Repr, BEq, DecidableEq

/-- Native line endings are LF in the POSIX checkout. Unknown text
    values use the older crlf attribute, as in Git's convert_attrs. -/
def textMode (f : Fields) : String :=
  if ["set","unset","auto","input"].contains f.text then f.text else f.crlf

def buffered (f : Fields) : Bool :=
  (textMode f == "auto" && f.eol != "lf") || GitEncoding.buffered f.encoding

def mode (f : Fields) : Mode :=
  let setting := textMode f
  if f.eol != "crlf" || setting == "unset" then .keep
  else if setting == "auto" then .automatic
  else .force

structure Stats where
  bare : Nat := 0
  previousCR : Bool := false
  hasCR : Bool := false
  hasNul : Bool := false
  printable : Nat := 0
  controls : Nat := 0
  eof : Bool := false
  deriving Repr

def needsCR (previous : Bool) (b : UInt8) : Bool := b == 10 && !previous

def scan (s : Stats) (b : UInt8) : Stats :=
  let count := b != 13 && b != 10
  let control := b == 127 || (b < 32 && b != 8 && b != 9 && b != 12 && b != 27)
  { bare := if needsCR s.previousCR b then s.bare + 1 else s.bare
    previousCR := b == 13
    hasCR := s.hasCR || b == 13
    hasNul := s.hasNul || b == 0
    printable := if count && !control then s.printable + 1 else s.printable
    controls := if count && control then s.controls + 1 else s.controls
    eof := b == 26 }

/-- Automatic conversion leaves mixed endings, binary files and files
    already containing CRLF alone. The final DOS EOF does not count. -/
def Stats.convertible (s : Stats) : Bool :=
  !s.hasCR && !s.hasNul && s.controls - (if s.eof then 1 else 0) ≤ s.printable / 128

def extra (m : Mode) (raw : ByteArray) : Nat :=
  if m == .keep then 0
  else
    let stats := raw.data.foldl scan {}
    if m == .automatic && !stats.convertible then 0 else stats.bare

def write (s : ByteArray × Bool) (b : UInt8) : ByteArray × Bool :=
  let out := if needsCR s.2 b then s.1.push 13 else s.1
  (out.push b,b == 13)

def expand (raw : ByteArray) : ByteArray :=
  (raw.data.foldl write (ByteArray.empty,false)).1

/-- Account for growth in addition to the original, already charged
    cat-file frames. Refuse over-budget transformations before writing. -/
def convert (f : Fields) (raw : ByteArray) (left : Balance) : Option (ByteArray × Balance) := do
  let n := extra (mode f) raw
  let next ← left.reserve n 0
  return (if n == 0 then raw else expand raw, next)

def prepare (f : Fields) (oid : Package.GitSource.Id) (raw : ByteArray) (left : Balance) :
    Option (ByteArray × Balance) := do
  let (expanded,next) ← GitIdent.convert f.ident (buffered f) oid raw left
  let (lines,after) ← convert f expanded next
  GitLegacyEncoding.convert f.encoding lines after

def checkout (blobs : Array Blob) (fields : Array Fields) (files : Files) (left : Balance) :
    Except String (Files × Balance) := do
  unless blobs.size == fields.size do throw "Missing Git attribute record"
  let mut files := files
  let mut left := left
  for b in blobs, f in fields do
    let some raw := files[b.name]? | throw "Missing Git file"
    let some (out,next) := prepare f b.hash raw left | throw "Git checkout exceeds size limit"
    files := files.insert b.name out
    left := next
  return (files,left)

end Vnpm.Archive.GitAttributes
