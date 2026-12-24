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
  let some (out,left) := convert ⟨text,crlf,eol⟩ raw ⟨raw.size,1⟩ | return .null
  return .arr #[Lean.toJson (out.data.map UInt8.toNat), Lean.toJson left.bytes, Lean.toJson left.modules]

def run : IO Unit := do
  let path := "sub/行\n.txt"
  let input := String.intercalate "\x00" [path,"text","set",path,"crlf","unspecified",path,"eol","crlf",""]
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
  IO.println "Git attributes, automatic binary detection, CRLF and size accounting passed."

end Tests.GitAttributes
