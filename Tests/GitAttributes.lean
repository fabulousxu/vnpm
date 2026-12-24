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
