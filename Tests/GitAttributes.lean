import Lean.Data.Json
import Vnpm.Archive.GitAttributes

namespace Tests.GitAttributes

open Vnpm.Archive.GitAttributes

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
