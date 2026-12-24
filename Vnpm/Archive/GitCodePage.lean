import Vnpm.Archive.GitModules
import Vnpm.Archive.GitPageData
import Vnpm.Data.Binary

namespace Vnpm.Archive.GitCodePage

open GitModules

/-- Indices for one stateless page and the end of its unchanged ASCII prefix.
    Some pages have exceptions even among control characters. -/
structure Page where
  cells : ByteArray
  direct : Nat

def table (name : String) : Option Page :=
  match name.toUpper with
  | "GB2312" | "CN-GB" | "EUC-CN" | "EUCCN" | "CSGB2312" => some ⟨Data.gb2312, 128⟩
  | "GBK" | "GB13000" | "CP936" | "MS936" | "WINDOWS-936" => some ⟨Data.gbk, 128⟩
  | "GB18030" => some ⟨Data.gb18030, 128⟩
  | "BIG5" | "BIG-5" | "BIG-FIVE" | "BIGFIVE" | "CN-BIG5" | "CP950" => some ⟨Data.big5, 128⟩
  | "SJIS" | "SHIFT-JIS" | "SHIFT_JIS" | "CSSHIFTJIS" | "MS_KANJI" => some ⟨Data.sjis, 128⟩
  | "CP932" | "MS932" | "SJIS-OPEN" | "SJIS-WIN" | "WINDOWS-31J" => some ⟨Data.cp932, 128⟩
  | "EUC-JP" | "EUCJP" | "CSEUCPKDFMTJAPANESE" | "UJIS" => some ⟨Data.eucjp, 128⟩
  | "EUC-JP-MS" | "EUCJP-MS" | "EUCJP-OPEN" | "EUCJP-WIN" => some ⟨Data.eucjpms, 128⟩
  | "EUC-KR" | "EUCKR" | "CSEUCKR" => some ⟨Data.euckr, 128⟩
  | "CP949" | "MSCP949" | "UHC" => some ⟨Data.cp949, 128⟩
  | "JOHAB" | "MSCP1361" | "CP1361" => some ⟨Data.johab, 92⟩
  | "IBM932" | "IBM-932" | "CSIBM932" => some ⟨Data.ibm932, 26⟩
  | "IBM943" | "IBM-943" | "CSIBM943" => some ⟨Data.ibm943, 26⟩
  | "CP1250" | "WINDOWS-1250" | "MS-EE" => some ⟨Data.cp1250, 128⟩
  | "CP1251" | "WINDOWS-1251" | "MS-CYRL" => some ⟨Data.cp1251, 128⟩
  | "CP1253" | "WINDOWS-1253" | "MS-GREEK" => some ⟨Data.cp1253, 128⟩
  | "CP1254" | "WINDOWS-1254" | "MS-TURK" => some ⟨Data.cp1254, 128⟩
  | "CP1255" | "WINDOWS-1255" | "MS-HEBR" => some ⟨Data.cp1255, 128⟩
  | "CP1256" | "WINDOWS-1256" | "MS-ARAB" => some ⟨Data.cp1256, 128⟩
  | "CP1257" | "WINDOWS-1257" => some ⟨Data.cp1257, 128⟩
  | "CP1258" | "WINDOWS-1258" => some ⟨Data.cp1258, 128⟩
  | "CP874" | "WINDOWS-874" => some ⟨Data.cp874, 128⟩
  | "TIS620" | "TIS-620" | "TIS620-0" | "TIS620.2529-1" | "TIS620.2533-0" => some ⟨Data.tis620, 128⟩
  | "KOI8-R" | "KOI8R" | "CSKOI8R" => some ⟨Data.koi8r, 128⟩
  | "KOI8-U" | "KOI8U" => some ⟨Data.koi8u, 128⟩
  | "KOI8-RU" => some ⟨Data.koi8ru, 128⟩
  | "KOI8-T" => some ⟨Data.koi8t, 128⟩
  | "KOI8" | "KOI-8" => some ⟨Data.koi8, 128⟩
  | "MACINTOSH" | "MAC" | "CSMACINTOSH" => some ⟨Data.mac, 128⟩
  | "MAC-CYRILLIC" | "MACCYRILLIC" | "MACUK" | "MACUKRAINIAN" | "MAC-UK" => some ⟨Data.maccyr, 128⟩
  | "MS-MAC-CYRILLIC" | "MSMACCYRILLIC" => some ⟨Data.msmaccyr, 128⟩
  | "MAC-IS" | "MACIS" => some ⟨Data.macis, 128⟩
  | "MAC-CENTRALEUROPE" => some ⟨Data.macce, 128⟩
  | "MAC-SAMI" => some ⟨Data.macsami, 128⟩
  | "CP437" | "IBM437" | "437" | "CSPC8CODEPAGE437" => some ⟨Data.cp437, 128⟩
  | "CP850" | "IBM850" | "CSPC850MULTILINGUAL" | "850" => some ⟨Data.cp850, 128⟩
  | "CP866" | "IBM866" | "866" | "CSIBM866" => some ⟨Data.cp866, 128⟩
  | "ASCII" | "US-ASCII" | "ANSI_X3.4-1968" | "ANSI_X3.4-1986" | "ANSI_X3.4" | "CP367"
  | "CSASCII" | "IBM367" | "ISO-IR-6" | "ISO646-US" | "US" => some ⟨Data.us, 128⟩
  | "ISO-8859-2" | "ISO8859-2" | "ISO88592" | "ISO_8859-2" | "ISO_8859-2:1987" | "ISO-IR-101"
  | "LATIN2" | "L2" | "CSISOLATIN2" => some ⟨Data.iso2, 128⟩
  | "ISO-8859-3" | "ISO8859-3" | "ISO88593" | "ISO_8859-3" | "ISO_8859-3:1988" | "ISO-IR-109"
  | "LATIN3" | "L3" | "CSISOLATIN3" => some ⟨Data.iso3, 128⟩
  | "ISO-8859-4" | "ISO8859-4" | "ISO88594" | "ISO_8859-4" | "ISO_8859-4:1988" | "ISO-IR-110"
  | "LATIN4" | "L4" | "CSISOLATIN4" => some ⟨Data.iso4, 128⟩
  | "ISO-8859-5" | "ISO8859-5" | "ISO88595" | "ISO_8859-5" | "ISO_8859-5:1988" | "ISO-IR-144"
  | "CYRILLIC" | "CSISOLATINCYRILLIC" => some ⟨Data.iso5, 128⟩
  | "ISO-8859-6" | "ISO8859-6" | "ISO88596" | "ISO_8859-6" | "ISO_8859-6:1987" | "ISO-IR-127"
  | "ECMA-114" | "ASMO-708" | "ARABIC" | "CSISOLATINARABIC" => some ⟨Data.iso6, 128⟩
  | "ISO-8859-7" | "ISO8859-7" | "ISO88597" | "ISO_8859-7" | "ISO_8859-7:1987"
  | "ISO_8859-7:2003" | "ISO-IR-126" | "ECMA-118" | "ELOT_928" | "GREEK" | "GREEK8"
  | "CSISOLATINGREEK" => some ⟨Data.iso7, 128⟩
  | "ISO-8859-8" | "ISO8859-8" | "ISO88598" | "ISO_8859-8" | "ISO_8859-8:1988" | "ISO-IR-138"
  | "HEBREW" | "CSISOLATINHEBREW" => some ⟨Data.iso8, 128⟩
  | "ISO-8859-9" | "ISO8859-9" | "ISO88599" | "ISO_8859-9" | "ISO_8859-9:1989" | "ISO-IR-148"
  | "LATIN5" | "L5" | "CSISOLATIN5" => some ⟨Data.iso9, 128⟩
  | "ISO-8859-10" | "ISO8859-10" | "ISO885910" | "ISO_8859-10" | "ISO_8859-10:1992"
  | "ISO-IR-157" | "LATIN6" | "L6" | "CSISOLATIN6" => some ⟨Data.iso10, 128⟩
  | "ISO-8859-11" | "ISO8859-11" | "ISO885911" => some ⟨Data.iso11, 128⟩
  | "ISO-8859-13" | "ISO8859-13" | "ISO885913" | "LATIN7" | "L7" | "ISO-IR-179" => some ⟨Data.iso13, 128⟩
  | "ISO-8859-14" | "ISO8859-14" | "ISO885914" | "ISO_8859-14" | "ISO_8859-14:1998"
  | "ISO-IR-199" | "LATIN8" | "L8" | "ISO-CELTIC" => some ⟨Data.iso14, 128⟩
  | "ISO-8859-16" | "ISO8859-16" | "ISO885916" | "ISO_8859-16" | "ISO_8859-16:2001"
  | "ISO-IR-226" | "LATIN10" | "L10" => some ⟨Data.iso16, 128⟩
  | "ISO-8859-9E" | "ISO8859-9E" | "ISO88599E" | "ISO_8859-9E" => some ⟨Data.iso9e, 128⟩
  | _ => none

/-- Internal cells are either zero (empty), a one-based index or the
    first GB18030 pointer in a linear run, offset by 65536. Only the
    visited plane, block and 24-bit leaf are read. -/
def lookup (index : Page) (n : Nat) : Nat := Id.run do
  let plane := Binary.cell24 index.cells (n / 65536)
  if plane == 0 then return 0xffffff
  if 65536 ≤ plane then return plane + n % 65536
  let block := Binary.cell24 Data.planes ((plane - 1) * 1024 + n % 65536 / 64)
  if block == 0 then return 0xffffff
  if 65536 ≤ block then return block + n % 64
  return Binary.cell24 Data.blocks ((block - 1) * 64 + n % 64)

inductive Code where
  | empty
  | one (a : UInt8)
  | two (a b : UInt8)
  | three (a b c : UInt8)
  | four (a b c d : UInt8)
  deriving BEq, Repr

def quad (i : Nat) : Code :=
  .four (129 + i / 12600).toUInt8 (48 + i / 1260 % 10).toUInt8
    (129 + i / 10 % 126).toUInt8 (48 + i % 10).toUInt8

/-- An empty mapping consumes the character but emits no bytes. A
    missing mapping makes the entire input unsuitable for conversion. -/
def decode (word : Nat) : Option Code :=
  if word == 0xffffff then none
  else if word == 0xfffffe then some .empty
  else if word < 256 then some (.one word.toUInt8)
  else if word < 65536 then some (.two (word / 256).toUInt8 word.toUInt8)
  else if word < 0x800000 then some (quad (word - 65536))
  else some (.three (word / 65536).toUInt8 (word / 256).toUInt8 word.toUInt8)

def encode (index : Page) (c : Char) : Option Code :=
  if c.toNat < index.direct then some (.one c.toNat.toUInt8)
  else decode (lookup index c.toNat)

def Code.width : Code → Nat
  | .empty => 0
  | .one _ => 1
  | .two .. => 2
  | .three .. => 3
  | .four .. => 4

def Code.write (out : ByteArray) : Code → ByteArray
  | .empty => out
  | .one a => out.push a
  | .two a b => (out.push a).push b
  | .three a b c => ((out.push a).push b).push c
  | .four a b c d => (((out.push a).push b).push c).push d

def count (index : Page) (size : Option Nat) (c : Char) : Option Nat := do
  return (← size) + (← encode index c).width

def push (index : Page) (out : Option ByteArray) (c : Char) : Option ByteArray := do
  return Code.write (← out) (← encode index c)

def size (index : Page) (s : String) : Option Nat :=
  s.foldl (count index) (some 0)

def write (index : Page) (s : String) : Option ByteArray :=
  s.foldl (push index) (some .empty)

/-- Validate the complete string before reserving bytes or writing output.
    Git keeps the original bytes when even one character is unmappable. -/
def convert (index : Page) (raw : ByteArray) (left : Balance) : Option (ByteArray × Balance) := do
  let some text := String.fromUTF8? raw | return (raw,left)
  let some len := size index text | return (raw,left)
  let next ← left.reserve (len - raw.size) 0
  return (← write index text,next)

end Vnpm.Archive.GitCodePage
