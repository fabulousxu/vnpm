import Vnpm.Archive.GitModules

namespace Vnpm.Archive.GitEncoding

open GitModules

/-- Native byte order in these POSIX fixtures is little-endian. An
    explicit LE or BE does not emit a marker unless separately requested. -/
structure Wide where
  utf32 : Bool
  big : Bool
  bom : Bool
  deriving Repr, BEq

def buffered (name : String) : Bool :=
  !["","UTF-8","UTF8"].contains name.toUpper

def wide (name : String) : Option Wide :=
  match name.toUpper with
  | "UTF16" | "UTF-16" | "UTF16LE-BOM" | "UTF-16LE-BOM" => some ⟨false,false,true⟩
  | "UTF16BE-BOM" | "UTF-16BE-BOM" => some ⟨false,true,true⟩
  | "UTF16LE" | "UTF-16LE" => some ⟨false,false,false⟩
  | "UTF16BE" | "UTF-16BE" => some ⟨false,true,false⟩
  | "UTF32" | "UTF-32" => some ⟨true,false,true⟩
  | "UTF32LE" | "UTF-32LE" => some ⟨true,false,false⟩
  | "UTF32BE" | "UTF-32BE" => some ⟨true,true,false⟩
  | _ => none

def unit16 (big : Bool) (out : ByteArray) (n : Nat) : ByteArray :=
  let low := n.toUInt8
  let high := (n / 256).toUInt8
  if big then (out.push high).push low else (out.push low).push high

def unit32 (big : Bool) (out : ByteArray) (n : Nat) : ByteArray :=
  if big then unit16 true (unit16 true out (n / 65536)) n
  else unit16 false (unit16 false out n) (n / 65536)

def scalar (format : Wide) (out : ByteArray) (c : Char) : ByteArray :=
  let n := c.toNat
  if format.utf32 then unit32 format.big out n
  else if n < 65536 then unit16 format.big out n
  else
    let high := 0xd800 + (n - 65536) / 1024
    let low := 0xdc00 + (n - 65536) % 1024
    unit16 format.big (unit16 format.big out high) low

def width (format : Wide) (n : Nat) (c : Char) : Nat :=
  n + if format.utf32 || c.toNat ≥ 65536 then 4 else 2

def initial (format : Wide) : ByteArray :=
  if format.bom then scalar format ByteArray.empty '\uFEFF' else ByteArray.empty

def size (format : Wide) (s : String) : Nat :=
  s.foldl (width format) (initial format).size

def encode (format : Wide) (s : String) : ByteArray :=
  s.foldl (scalar format) (initial format)

/-- Git skips conversion for empty files. Invalid input is kept as a
    whole, including any preceding ident and line-ending conversions.
    Reserve the exact additional bytes before emitting any wide units. -/
def convert (name : String) (raw : ByteArray) (left : Balance) : Option (ByteArray × Balance) := do
  if raw.size == 0 then return (raw,left)
  let some format := wide name | return (raw,left)
  let some s := String.fromUTF8? raw | return (raw,left)
  let next ← left.reserve (size format s - raw.size) 0
  return (encode format s,next)

end Vnpm.Archive.GitEncoding
