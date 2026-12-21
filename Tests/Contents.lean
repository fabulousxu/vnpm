import Lean.Data.Json
import Vnpm.Runtime.Contents
import Vnpm.CLI.TarLog

namespace Tests.Contents

open Vnpm Vnpm.Archive.Contents

def check (input : String) : IO Lean.Json := do
  let .ok obj := Json.parse input | throw (IO.userError "malformed tar listing case")
  let some bytes := Binary.decode64 (obj.text "bytes") | throw (IO.userError "invalid listing bytes")
  match ← Runtime.contents (obj.get "pkg") bytes with
  | .error msg => throw (IO.userError msg)
  | .ok r => return .str r.json.render

def run : IO Unit := do
  unless outputName "@acme/lib" "1.0.0" == "acme-lib-1.0.0.tgz" &&
      outputName "/../lib" "\\..\\x" == "-..-lib--..-x.tgz" &&
      (destination "../lib" "a/b").toOption.any (·.parts == ["..-lib-a-b.tgz"]) &&
      (destination "bad\x00" "1").isOk == false do throw (IO.userError "unsafe output path")
  let hs : List Archive.Tar.Header := [
    ⟨"package/a10",1,5,48⟩, ⟨"package/X",2,12,48⟩, ⟨"package/a2",3,3,48⟩,
    ⟨"package/node_modules/a/a",4,1,48⟩, ⟨"package/node_modules/@s/y",5,0,50⟩,
    ⟨"package/node_modules/a/node_modules/z",4,1,48⟩, ⟨"other/node_modules/p",5,0,53⟩]
  let r := report (.obj [("name",.str "a"),("version",.str "1")]) 256 "sha1" "sha512" hs
  unless r.id == "a@1" && r.entryCount == 7 && r.unpackedSize == 22 &&
      r.bundled == ["a","@s/y"] && (r.files.take 3).map File.path == ["X","a2","a10"] do
    throw (IO.userError "tarball listing order, totals or bundle names")
  let .error _ ← Runtime.contents .null "invalid".toUTF8 | throw (IO.userError "accepted invalid tar")
  IO.println "Pack filenames, bundle names, entry ordering and corrupt tar rejection passed."

end Tests.Contents
