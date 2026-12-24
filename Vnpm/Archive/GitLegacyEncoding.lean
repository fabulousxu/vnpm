import Vnpm.Archive.GitEncoding
import Vnpm.Archive.GitUcs4
import Vnpm.Archive.GitCodePage

namespace Vnpm.Archive.GitLegacyEncoding

open GitModules

inductive Page where
  | latin1 | latin9 | windows
  deriving Repr, DecidableEq

def page (name : String) : Option Page :=
  match name.toUpper with
  | "LATIN1" | "LATIN-1" | "L1" | "ISO8859-1" | "ISO-8859-1" | "ISO_8859-1" | "ISO88591"
  | "ISO_8859-1:1987" | "ISO-IR-100" | "CSISOLATIN1" | "IBM819" | "CP819" => some .latin1
  | "LATIN9" | "LATIN-9" | "ISO8859-15" | "ISO-8859-15" | "ISO_8859-15"
  | "ISO885915" | "ISO_8859-15:1998" | "ISO-IR-203" => some .latin9
  | "CP1252" | "WINDOWS-1252" | "MS-ANSI" => some .windows
  | _ => none

def latin9 : List (Char × UInt8) :=
  [('€',0xa4),('Š',0xa6),('š',0xa8),('Ž',0xb4),('ž',0xb8),('Œ',0xbc),('œ',0xbd),('Ÿ',0xbe)]

def windows : List (Char × UInt8) :=
  [('€',0x80),('‚',0x82),('ƒ',0x83),('„',0x84),('…',0x85),('†',0x86),('‡',0x87),
   ('ˆ',0x88),('‰',0x89),('Š',0x8a),('‹',0x8b),('Œ',0x8c),('Ž',0x8e),
   ('‘',0x91),('’',0x92),('“',0x93),('”',0x94),('•',0x95),('–',0x96),('—',0x97),
   ('˜',0x98),('™',0x99),('š',0x9a),('›',0x9b),('œ',0x9c),('ž',0x9e),('Ÿ',0x9f)]

/-- A replaced code point is not representable by the byte now occupied
    by another character. In CP1252 all C1 code points are excluded. -/
def byte (p : Page) (c : Char) : Option UInt8 :=
  if c.toNat < 128 then some c.toNat.toUInt8
  else if c.toNat < 256 then
    let b := c.toNat.toUInt8
    match p with
    | .latin1 => some b
    | .latin9 => if latin9.any (·.2 == b) then none else some b
    | .windows => if c.toNat < 160 then none else some b
  else
    match p with
    | .latin1 => none
    | .latin9 => latin9.lookup c
    | .windows => windows.lookup c

def push (p : Page) (out : Option ByteArray) (c : Char) : Option ByteArray := do
  return (← out).push (← byte p c)

/-- glibc consumes Unicode tags without producing bytes for these legacy
    encodings. Other unrepresentable scalars still cancel conversion. -/
def keep (c : Char) : Bool :=
  c.toNat < 0xe0000 || 0xe0080 ≤ c.toNat

def emit (p : Page) (out : Option ByteArray) (c : Char) : Option ByteArray :=
  if keep c then push p out c else out

/-- If any code point cannot be represented, discard the entire partial
    conversion. No replacement byte is introduced. -/
def single (p : Page) (raw : ByteArray) : ByteArray := Id.run do
  let some s := String.fromUTF8? raw | return raw
  return (s.foldl (emit p) (some .empty)).getD raw

def ucs2 (name : String) : Option GitEncoding.Wide :=
  match name.toUpper with
  | "UCS-2" | "UCS2" | "UCS-2LE" | "UNICODELITTLE" | "ISO-10646/UCS2" => some ⟨false,false,false⟩
  | "UCS-2BE" | "UNICODEBIG" => some ⟨false,true,false⟩
  | "UNICODE" | "CSUNICODE" => some ⟨false,false,true⟩
  | _ => none

def addVisible (s : String) (c : Char) : String :=
  if keep c then s.push c else s

def visible (s : String) : String := s.foldl addVisible ""

def supplementary (s : String) : Bool :=
  s.foldl (fun yes c => yes || c.toNat ≥ 65536) false

/-- UCS-2 rejects non-tag supplementary scalars. Even if every scalar
    is omitted, a non-empty file may still require the byte order mark.
    Account for growth relative to the original, unfiltered blob. -/
def narrow (f : GitEncoding.Wide) (raw : ByteArray) (left : Balance) :
    Option (ByteArray × Balance) := do
  if raw.size == 0 then return (raw,left)
  let some s := String.fromUTF8? raw | return (raw,left)
  let text := visible s
  if supplementary text then return (raw,left)
  let next ← left.reserve (GitEncoding.size f text - raw.size) 0
  return (GitEncoding.encode f text,next)

def convert (name : String) (raw : ByteArray) (left : Balance) : Option (ByteArray × Balance) :=
  if name.isEmpty then some (raw,left)
  else match page name with
  | some p => some (single p raw,left)
  | none =>
    match GitCodePage.table name with
    | some index => GitCodePage.convert index raw left
    | none =>
      match ucs2 name with
      | some f => narrow f raw left
      | none =>
        match GitUcs4.order name with
        | some big => GitUcs4.convert big raw left
        | none => GitEncoding.convert name raw left

end Vnpm.Archive.GitLegacyEncoding
