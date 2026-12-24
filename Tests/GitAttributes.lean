import Lean.Data.Json
import Vnpm.Archive.GitAttributes

namespace Tests.GitAttributes

open Vnpm.Archive.GitAttributes

/-- Compare the entire mapping, including empty results, with the test
    generator's scalar/length/payload records. Surrogates have no Char. -/
def mapping (name : String) : IO Unit := do
  let some index := Vnpm.Archive.GitCodePage.table name |
    throw (IO.userError s!"unknown encoding {name}")
  let output ← IO.getStdout
  for plane in [:17] do
    let mut buf := ByteArray.empty
    for i in [:65536] do
      let n := plane * 65536 + i
      if 0xd800 ≤ n && n ≤ 0xdfff then continue
      let some code := Vnpm.Archive.GitCodePage.encode index (Char.ofNat n) | continue
      buf := ((buf.push i.toUInt8).push (i / 256).toUInt8).push plane.toUInt8
      buf := code.write (buf.push code.width.toUInt8)
    output.write buf

/-- A Latin-1 codepoint represents exactly one byte in the fixture input. -/
def probe (s : String) : Lean.Json := Id.run do
  let text :: crlf :: eol :: rest := s.splitOn "\n" | return .null
  let chars := (String.intercalate "\n" rest).toList
  if chars.any (·.toNat > 255) then return .null
  let raw := ByteArray.mk (chars.map (·.toNat.toUInt8)).toArray
  let some (out,left) := convert {text,crlf,eol} raw ⟨raw.size,1⟩ | return .null
  return .arr #[Lean.toJson (out.data.map UInt8.toNat), Lean.toJson left.bytes, Lean.toJson left.modules]

def identProbe (s : String) : Lean.Json := Id.run do
  let ident :: sha :: text :: crlf :: eol :: rest := s.splitOn "\n" | return .null
  let some oid := Vnpm.Package.GitSource.id? sha | return .null
  let chars := (String.intercalate "\n" rest).toList
  if chars.any (·.toNat > 255) then return .null
  let raw := ByteArray.mk (chars.map (·.toNat.toUInt8)).toArray
  let some (out,_) := prepare {text,crlf,eol,ident := ident == "set"} oid raw ⟨65536,1⟩ | return .null
  return Lean.toJson (out.data.map UInt8.toNat)

def encodingProbe (s : String) : Lean.Json := Id.run do
  let encoding :: ident :: sha :: text :: crlf :: eol :: rest := s.splitOn "\n" | return .null
  let some oid := Vnpm.Package.GitSource.id? sha | return .null
  let chars := (String.intercalate "\n" rest).toList
  if chars.any (·.toNat > 255) then return .null
  let raw := ByteArray.mk (chars.map (·.toNat.toUInt8)).toArray
  let f : Fields := {encoding,text,crlf,eol,ident := ident == "set"}
  let some (out,_) := prepare f oid raw ⟨65536,1⟩ | return .null
  return Lean.toJson (out.data.map UInt8.toNat)

open Vnpm.Archive.GitAttributeRules

def rules : IO Unit := do
  for path in [".git/.gitattributes","dir/.GiT/.gitattributes","../.gitattributes",
      "/.gitattributes","a//.gitattributes","etc/other","any.gitattributes","a\\b/.gitattributes"] do
    if isRules path then throw (IO.userError ("unexpected attribute path " ++ path))
  let names := ancestors #["src/dir/package.json","src/b"]
  unless names.size == 3 && names.contains ".gitattributes" && names.contains "src/.gitattributes" &&
      names.contains "src/dir/.gitattributes" && isRules "src/.gitattributes" do
    throw (IO.userError "ancestor attributes for a projected manifest")
  let same := "  # ident=set\n\"x\\\" text=unset y\" ident=setter\ntext=unset -text other=unset\n"
  let source := "*.txt\ttext=unset ident=set crlf=set\r\n[attr]m ident=unset text=set"
  let expected := "*.txt\ttext=Unset ident=Set crlf=Set\r\n[attr]m ident=Unset text=Set"
  unless query (same ++ source).toUTF8 == (same ++ expected).toUTF8 &&
      query (ByteArray.mk #[255,0,1,2]) == ByteArray.mk #[255,0,1,2] do
    throw (IO.userError "Git attribute literals, quoted pattern and comments")

def encoding (oid : Vnpm.Package.GitSource.Id) : IO Unit := do
  let input := String.intercalate "\x00" ["p","text","set","p","crlf","unspecified","p","eol","crlf",
    "p","ident","unspecified","p","working-tree-encoding","UTF-16",""]
  let f : Fields := {text := "set", eol := "crlf", encoding := "UTF-16"}
  unless (decodeFields #["p"] input true).toOption == some #[f] &&
      !(decodeFields #["p"] (input.replace "UTF-16" "set") true).isOk &&
      !(decodeFields #["p"] (input.replace "p\x00working-tree" "q\x00working-tree") true).isOk &&
      !(decodeFields #["p"] (input.replace "working-tree-encoding" "ident") true).isOk &&
      !(decodeFields #["p"] (input.dropEnd 1).toString true).isOk do
    throw (IO.userError "encoding attribute path, type and framing")
  let bytes := ByteArray.mk #[255,254,65,0,13,0,10,0]
  let invalid := ByteArray.mk #[97,255,10]
  unless prepare f oid "A\n".toUTF8 ⟨6,5⟩ == some (bytes,⟨0,5⟩) &&
      (prepare f oid "A\n".toUTF8 ⟨5,5⟩).isNone &&
      prepare f oid .empty ⟨0,5⟩ == some (.empty,⟨0,5⟩) &&
      prepare f oid invalid ⟨1,5⟩ == some (ByteArray.mk #[97,255,13,10],⟨0,5⟩) &&
      prepare {encoding := "UTF-16BE"} oid "🧡".toUTF8 ⟨0,1⟩ ==
        some (ByteArray.mk #[216,62,221,225],⟨0,1⟩) &&
      prepare {encoding := "UTF-32"} oid "A".toUTF8 ⟨7,3⟩ ==
        some (ByteArray.mk #[255,254,0,0,65,0,0,0],⟨0,3⟩) do
    throw (IO.userError "Unicode marker, invalid data, endian order and exact budget")

def legacyEncoding (oid : Vnpm.Package.GitSource.Id) : IO Unit := do
  let sample := "é€œŸ".toUTF8
  let code := fun name raw => prepare {encoding := name} oid raw ⟨0,2⟩
  unless code "latin1" sample == some (sample,⟨0,2⟩) &&
      code "ISO-8859-15" sample == some (ByteArray.mk #[233,164,189,190],⟨0,2⟩) &&
      code "WINDOWS-1252" sample == some (ByteArray.mk #[233,128,156,159],⟨0,2⟩) &&
      code "CP1252" "é\u0081".toUTF8 == some ("é\u0081".toUTF8,⟨0,2⟩) &&
      code "UCS-2" "A🧡".toUTF8 == some ("A🧡".toUTF8,⟨0,2⟩) &&
      (code "UCS-4" "A".toUTF8).isNone &&
      prepare {encoding := "UCS-4"} oid "A".toUTF8 ⟨3,2⟩ ==
        some (ByteArray.mk #[0,0,0,65],⟨0,2⟩) do
    throw (IO.userError "single-byte encoding, fallback and UCS limits")

def chineseEncoding (oid : Vnpm.Package.GitSource.Id) : IO Unit := do
  let code := fun name raw => prepare {encoding := name} oid raw ⟨0,3⟩
  let plain := "中文".toUTF8
  let bad := ByteArray.mk #[0xc0,0x80,0xff]
  let withHole := "中\ue78d文".toUTF8
  let grow := (String.singleton (Char.ofNat 128)).toUTF8
  let marks := String.ofList [Char.ofNat 0x10000, Char.ofNat 0x20087]
  let tag := String.singleton (Char.ofNat 0xe0061)
  unless code "gbk" plain == some (ByteArray.mk #[0xd6,0xd0,0xce,0xc4],⟨0,3⟩) &&
      code "Big-5" plain == some (ByteArray.mk #[0xa4,0xa4,0xa4,0xe5],⟨0,3⟩) &&
      code "GB2312" tag.toUTF8 == some (.empty,⟨0,3⟩) &&
      code "GBK" .empty == some (.empty,⟨0,3⟩) &&
      code "GB-18030" plain == some (plain,⟨0,3⟩) &&
      code "GB18030" bad == some (bad,⟨0,3⟩) &&
      code "GB18030" withHole == some (withHole,⟨0,3⟩) &&
      code "GB18030" marks.toUTF8 == some (ByteArray.mk #[0x90,0x30,0x81,0x30,0xfe,0x51],⟨0,3⟩) &&
      (prepare {encoding := "GB18030"} oid grow ⟨1,4⟩).isNone &&
      prepare {encoding := "GB18030"} oid grow ⟨2,4⟩ ==
        some (ByteArray.mk #[0x81,0x30,0x81,0x30],⟨0,4⟩) do
    throw (IO.userError "Chinese encoding, empty and missing mappings, exact byte budget")

def japaneseKoreanEncoding (oid : Vnpm.Package.GitSource.Id) : IO Unit := do
  let code := fun name raw => prepare {encoding := name} oid raw ⟨0,1⟩
  let ctrl := ByteArray.mk #[26,28,127]
  let extra := "髙".toUTF8
  let grow := "˘".toUTF8
  let mixed := "한\\국".toUTF8
  let syllable := "갂".toUTF8
  unless code "SJIS" "日ｶ".toUTF8 == some (ByteArray.mk #[0x93,0xfa,0xb6],⟨0,1⟩) &&
      code "Shift_JIS" extra == some (extra,⟨0,1⟩) &&
      code "cp932" extra == some (ByteArray.mk #[0xfb,0xfc],⟨0,1⟩) &&
      code "EUC-JP-MS" extra == some (ByteArray.mk #[0x8f,0xf4,0xfb],⟨0,1⟩) &&
      (code "EUCJP" grow).isNone &&
      prepare {encoding := "EUC-JP"} oid grow ⟨1,1⟩ ==
        some (ByteArray.mk #[0x8f,0xa2,0xaf],⟨0,1⟩) &&
      code "IBM-932" ctrl == some (ByteArray.mk #[127,26,28],⟨0,1⟩) &&
      code "IBM943" ctrl == some (ByteArray.mk #[127,26,28],⟨0,1⟩) &&
      code "CP932" ctrl == some (ctrl,⟨0,1⟩) &&
      code "EUC-KR" syllable == some (syllable,⟨0,1⟩) &&
      code "uhc" syllable == some (ByteArray.mk #[0x81,0x41],⟨0,1⟩) &&
      code "JOHAB" mixed == some (mixed,⟨0,1⟩) &&
      code "CP1361" "한₩".toUTF8 == some (ByteArray.mk #[0xd0,0x65,0x5c],⟨0,1⟩) do
    throw (IO.userError "Japanese and Korean encodings, ASCII control exceptions and three-byte growth")

def singleBytePages (oid : Vnpm.Package.GitSource.Id) : IO Unit := do
  let tag := String.singleton (Char.ofNat 0xe0065)
  let code := fun name (s : String) => prepare {encoding := name} oid s.toUTF8 ⟨0,2⟩
  let whole := "Я🧡".toUTF8
  unless code "CP1250" "Ł" == some (ByteArray.mk #[0xa3],⟨0,2⟩) &&
      code "ms-cyrl" "Я" == some (ByteArray.mk #[0xdf],⟨0,2⟩) &&
      code "CP1251" ("Я" ++ tag ++ "Ж") == some (ByteArray.mk #[0xdf,0xc6],⟨0,2⟩) &&
      code "CP1251" "Я🧡" == some (whole,⟨0,2⟩) &&
      code "MS-GREEK" "α" == some (ByteArray.mk #[0xe1],⟨0,2⟩) &&
      code "CP1254" "İ" == some (ByteArray.mk #[0xdd],⟨0,2⟩) &&
      code "Windows-1255" "\ufb2c" == some (ByteArray.mk #[0xf9,0xcc,0xd1],⟨0,2⟩) &&
      code "CP1256" "\u0639" == some (ByteArray.mk #[0xda],⟨0,2⟩) &&
      code "CP1257" "Ā" == some (ByteArray.mk #[0xc2],⟨0,2⟩) &&
      code "CP1258" "ấ" == some (ByteArray.mk #[0xe2,0xec],⟨0,2⟩) &&
      code "CP874" "ก" == some (ByteArray.mk #[0xa1],⟨0,2⟩) &&
      code "KOI8-R" "Я" == some (ByteArray.mk #[0xf1],⟨0,2⟩) &&
      code "KOI8-U" "є" == some (ByteArray.mk #[0xa4],⟨0,2⟩) &&
      code "MACINTOSH" "é" == some (ByteArray.mk #[0x8e],⟨0,2⟩) &&
      code "CP866" "Я" == some (ByteArray.mk #[0x9f],⟨0,2⟩) &&
      code "US-ASCII" ("a" ++ tag ++ "b") == some ("ab".toUTF8,⟨0,2⟩) do
    throw (IO.userError "Windows, KOI8, DOS, Macintosh and ASCII checkout bytes")

def isoEncoding (oid : Vnpm.Package.GitSource.Id) : IO Unit := do
  let cases : List (String × String × UInt8) :=
    [("L2","Ł",0xa3),("LATIN3","Ħ",0xa1),("ISO-8859-4","ĸ",0xa2),("CYRILLIC","Я",0xcf),
     ("ASMO-708","\u0639",0xd9),("GREEK","α",0xe1),("HEBREW","\u05e9",0xf9),
     ("L5","İ",0xdd),("ISO88599E","Ə",0xc6),("LATIN6","ŧ",0xbb),("ISO-8859-11","ก",0xa1),
     ("ISO-IR-179","Ā",0xc2),("ISO-CELTIC","Ẁ",0xa8),("L10","Ț",0xde)]
  for (name,s,b) in cases do
    unless prepare {encoding := name} oid s.toUTF8 ⟨0,2⟩ == some (ByteArray.mk #[b],⟨0,2⟩) &&
        prepare {encoding := name} oid (s ++ "🧡").toUTF8 ⟨0,2⟩ == some ((s ++ "🧡").toUTF8,⟨0,2⟩) do
      throw (IO.userError s!"ISO-8859 conversion and whole-file fallback for {name}")

def tags (oid : Vnpm.Package.GitSource.Id) : IO Unit := do
  let tag := String.singleton (Char.ofNat 0xe0061)
  let sample := ("A" ++ tag ++ "B").toUTF8
  let unknown := ("A" ++ tag ++ "🧡").toUTF8
  let code := fun name raw => prepare {encoding := name} oid raw ⟨0,2⟩
  unless code "LATIN1" sample == some ("AB".toUTF8,⟨0,2⟩) &&
      code "CP1252" tag.toUTF8 == some (.empty,⟨0,2⟩) &&
      code "CP1252" unknown == some (unknown,⟨0,2⟩) &&
      code "UCS-2BE" sample == some (ByteArray.mk #[0,65,0,66],⟨0,2⟩) &&
      code "UCS-2" unknown == some (unknown,⟨0,2⟩) &&
      code "UNICODE" .empty == some (.empty,⟨0,2⟩) &&
      code "UNICODE" tag.toUTF8 == some (ByteArray.mk #[255,254],⟨0,2⟩) &&
      code "CSUNICODE" sample == some (ByteArray.mk #[255,254,65,0,66,0],⟨0,2⟩) &&
      (prepare {encoding := "UNICODE"} oid "A".toUTF8 ⟨2,2⟩).isNone &&
      prepare {encoding := "UNICODE"} oid "A".toUTF8 ⟨3,2⟩ ==
        some (ByteArray.mk #[255,254,65,0],⟨0,2⟩) do
    throw (IO.userError "Git tags, supplementary values, original growth and marker")

def ucs4 (oid : Vnpm.Package.GitSource.Id) : IO Unit := do
  let code := fun name raw => prepare {encoding := name} oid raw ⟨0,2⟩
  let old := ByteArray.mk #[0xf4,0x90,0x80,0x80]
  let max := ByteArray.mk #[0xfd,0xbf,0xbf,0xbf,0xbf,0xbf]
  unless code "UTF-32BE" old == some (old,⟨0,2⟩) &&
      code "UCS-4" old == some (ByteArray.mk #[0,17,0,0],⟨0,2⟩) &&
      code "UCS-4LE" old == some (ByteArray.mk #[0,0,17,0],⟨0,2⟩) &&
      code "ISO-10646" max == some (ByteArray.mk #[127,255,255,255],⟨0,2⟩) &&
      (prepare {encoding := "UCS4"} oid (max.push 65) ⟨0,2⟩).isNone &&
      prepare {encoding := "UCS4"} oid (max.push 65) ⟨1,2⟩ ==
        some (ByteArray.mk #[127,255,255,255,0,0,0,65],⟨0,2⟩) do
    throw (IO.userError "Git UCS-4 and UTF-32 byte ranges and growth")
  for raw in [ByteArray.mk #[0xed,0xa0,0x80], ByteArray.mk #[0xf4,0x90,0x80],
      ByteArray.mk #[0xf8,0x87,0xbf,0xbf,0xbf], max.push 0x80, max.push 0xfe] do
    unless code "UCS4" raw == some (raw,⟨0,2⟩) do
      throw (IO.userError "Git UCS-4 whole-file fallback")

def run : IO Unit := do
  rules
  let path := "sub/行\n.txt"
  let input := String.intercalate "\x00" [path,"text","set",path,"crlf","unspecified",path,"eol","crlf",
    path,"ident","unspecified",""]
  let crlf : Fields := {text := "set", eol := "crlf"}
  let auto : Fields := {crlf with text := "auto"}
  unless (decodeFields #[path] input).toOption == some #[crlf] &&
      !(decodeFields #[path] (input ++ "extra")).isOk && !(decodeFields #["other"] input).isOk &&
      !(decodeFields #[path] (input.dropEnd 1).toString).isOk &&
      !(decodeFields #[path] (input.replace "crlf\x00unspecified" "eol\x00unspecified")).isOk do
    throw (IO.userError "Git attribute framing")
  let raw := "one\r\ntwo\nthree\n".toUTF8
  let out := "one\r\ntwo\r\nthree\r\n".toUTF8
  unless convert crlf raw ⟨2,3⟩ == some (out,⟨0,3⟩) &&
      (convert crlf raw ⟨1,3⟩).isNone && convert auto raw ⟨0,3⟩ == some (raw,⟨0,3⟩) &&
      convert {} raw ⟨0,3⟩ == some (raw,⟨0,3⟩) &&
      extra .automatic "NUL\x00\n".toUTF8 == 0 && extra .automatic "\n\x1a".toUTF8 == 1 do
    throw (IO.userError "Git CRLF conversion, binary detection and size budget")
  let sha := String.ofList (List.replicate 40 'b')
  let some oid := Vnpm.Package.GitSource.id? sha | throw (IO.userError "missing Git ID")
  encoding oid
  legacyEncoding oid
  chineseEncoding oid
  japaneseKoreanEncoding oid
  singleBytePages oid
  isoEncoding oid
  tags oid
  ucs4 oid
  let tag := ("$Id: " ++ sha ++ " $").toUTF8
  let f : Fields := {ident := true}
  unless prepare f oid "$Id$".toUTF8 ⟨43,3⟩ == some (tag,⟨0,3⟩) &&
      (prepare f oid "$Id$".toUTF8 ⟨42,3⟩).isNone &&
      prepare {f with eol := "crlf"} oid "$Id$\n".toUTF8 ⟨44,1⟩ ==
        some (tag ++ "\r\n".toUTF8,⟨0,1⟩) do
    throw (IO.userError "Git ident replacement and line ending budget")
  for sample in ["$Id: x y $","$Id: unfinished","$Id:\n$","$id$","$$Id$","$I$Id$"] do
    unless prepare f oid sample.toUTF8 ⟨0,1⟩ == some (sample.toUTF8,⟨0,1⟩) do
      throw (IO.userError ("unexpected Git ident replacement for " ++ sample))
  IO.println "Git attributes, automatic binary detection, CRLF and size accounting passed."

end Tests.GitAttributes
