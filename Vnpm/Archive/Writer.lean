import Vnpm.Archive.Tar

namespace Vnpm.Archive.Writer

open Tar

/-- The date used by pacote's portable tar options, in Unix seconds. -/
def epoch : Nat := 499162500

def zeroes (size : Nat) : ByteArray := ⟨Array.replicate size 0⟩

def paddedBytes (body : ByteArray) : ByteArray :=
  body ++ zeroes (padded body.size - body.size)

def octal (n width : Nat) : ByteArray :=
  let digits := String.ofList (Nat.toDigits 8 n)
  let text := if digits.length + 1 == width then digits
    else String.ofList (List.replicate (width - digits.length - 2) '0') ++ digits ++ " "
  (text ++ "\x00").toUTF8

def field (s : String) (width : Nat) : ByteArray := Id.run do
  let full := s.toUTF8
  if full.size ≤ width then return full ++ zeroes (width - full.size)
  -- Buffer.write never leaves a partial code point in the destination.
  let mut endPos := width
  for _ in [:4] do
    if (String.fromUTF8? (full.extract 0 endPos)).isSome then break
    endPos := endPos - 1
  return full.extract 0 endPos ++ zeroes (width-endPos)

structure Name where
  base : String
  dir : String
  extended : Bool

def split (name : String) : Name := Id.run do
  let extra := name.utf8ByteSize != name.length
  if name.utf8ByteSize < 100 then return ⟨name, "", extra⟩
  let names := name.splitOn "/"
  let mut rest := ""
  let mut dir := names
  for part in names.reverse do
    dir := dir.dropLast
    if dir.isEmpty then break
    rest := if rest.isEmpty then part else part ++ "/" ++ rest
    let parent := String.intercalate "/" dir
    if parent.utf8ByteSize ≤ 155 then
      if rest.utf8ByteSize ≤ 100 then return ⟨rest, parent, extra⟩
      return ⟨(rest.take 99).toString, parent, true⟩
  return ⟨(name.take 99).toString, "", true⟩

def headerFields (name : Name) (mode size : Nat) (kind : UInt8)
    (target : String) (directory : Bool) : ByteArray :=
  let timestamp := if directory then zeroes 12 else octal epoch 12
  let raw := field name.base 100 ++ octal mode 8 ++ zeroes 16 ++ octal size 12 ++
    timestamp ++ zeroes 8 ++ ByteArray.mk #[kind] ++ field target 100 ++
    "ustar\x0000".toUTF8 ++ zeroes 64 ++ octal 0 8 ++ octal 0 8 ++ field name.dir 155 ++ zeroes 12
  (octal (checksum raw) 8).copySlice 0 raw 148 8

def header (name : Name) (mode size : Nat) (kind : UInt8) : ByteArray :=
  headerFields name mode size kind "" false

def record (key value : String) : String :=
  let body := " " ++ key ++ "=" ++ value ++ "\n"
  let digits := (toString body.utf8ByteSize).length
  let initial := body.utf8ByteSize + digits
  let count := if (toString initial).length > digits then initial + 1 else initial
  toString count ++ body

def extensionFields (path : String) (size : Nat) (target : String) (directory : Bool) : ByteArray :=
  let label := if directory then (path.dropEnd 1).toString else path
  let base := (label.splitOn "/").getLast?.getD ""
  let filename := ("PaxHeader/" ++ base).take 99
  let link := if target.isEmpty then "" else record "linkpath" target
  let time := if directory then "" else record "mtime" (toString epoch)
  let body := (record "path" path ++ link ++ time ++ record "size" (toString size)).toUTF8
  headerFields (split filename.toString) 0o644 body.size 120 "" directory ++ paddedBytes body

def extension (path : String) (size : Nat) : ByteArray :=
  extensionFields path size "" false

def entry (file : Entry) : ByteArray :=
  let path := "package/" ++ file.path.text
  let name := split path
  let pre := if name.extended then extension path file.bytes.size else ByteArray.empty
  pre ++ header name file.mode file.bytes.size 48 ++ paddedBytes file.bytes

abbrev Contents := String × Nat × ByteArray × Bool × Bool

def contents (files : Array Entry) : Array Contents :=
  files.map fun f => (f.path.text, f.mode, f.bytes, f.directory, f.regular)

def encode (files : Array Entry) (bound : Nat) : Except String ByteArray := do
  let mut out := ByteArray.empty
  for f in files do
    if f.directory || !f.regular || f.mode > 0o7777 then throw "unsupported tar member"
    if f.bytes.size >= 0o100000000000 || out.size + f.bytes.size + 1536 > bound then
      throw "archive exceeds output limit"
    out := out ++ entry f
  if out.size + 1024 > bound then throw "archive exceeds output limit"
  return out ++ zeroes 1024

/-- Only return the encoded bytes when our strict reader reconstructs all
    paths, modes, contents and file kinds in their original order. -/
def write (files : Array Entry) (bound := 512 * 1024 * 1024) : Except String ByteArray :=
  match encode files bound with
  | .error e => .error e
  | .ok data =>
    match Tar.read data with
    | .error e => .error e
    | .ok actual =>
      if data.size ≤ bound ∧ contents actual = contents files then .ok data
      else .error "tar round trip failed"

end Vnpm.Archive.Writer
