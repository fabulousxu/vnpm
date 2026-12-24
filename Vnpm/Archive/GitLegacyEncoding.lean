import Vnpm.Archive.GitEncoding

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

/-- If any code point cannot be represented, discard the entire partial
    conversion. No replacement byte is introduced. -/
def single (p : Page) (raw : ByteArray) : ByteArray := Id.run do
  let some s := String.fromUTF8? raw | return raw
  return (s.foldl (push p) (some .empty)).getD raw

def supplementary (raw : ByteArray) : Bool :=
  (String.fromUTF8? raw).any fun s => s.foldl (fun yes c => yes || c.toNat ≥ 65536) false

/-- UCS-2 cannot encode a surrogate pair. UCS-4 without a suffix uses
    big-endian order here. Neither encoding implies a byte order mark. -/
def wideName (name : String) (raw : ByteArray) : String :=
  match name.toUpper with
  | "UCS-2" | "UCS2" | "UCS-2LE" => if supplementary raw then "" else "UTF-16LE"
  | "UCS-2BE" => if supplementary raw then "" else "UTF-16BE"
  | "UCS-4" | "UCS4" | "UCS-4BE" => "UTF-32BE"
  | "UCS-4LE" => "UTF-32LE"
  | _ => name

def convert (name : String) (raw : ByteArray) (left : Balance) : Option (ByteArray × Balance) :=
  if name.isEmpty then some (raw,left)
  else match page name with
  | some p => some (single p raw,left)
  | none => GitEncoding.convert (wideName name raw) raw left

end Vnpm.Archive.GitLegacyEncoding
