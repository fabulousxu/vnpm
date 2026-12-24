import Lean.Data.Json
import Vnpm.Runtime.Contents
import Vnpm.Runtime.Config
import Vnpm.CLI.TarLog

namespace Tests.Contents

open Vnpm Vnpm.Archive.Contents

def check (input : String) : IO Lean.Json := do
  let .ok obj := Json.parse input | throw (IO.userError "malformed tar listing case")
  let some bytes := Binary.decode64 (obj.text "bytes") | throw (IO.userError "invalid listing bytes")
  match ← Runtime.contents (obj.get "pkg") bytes (← Runtime.context).nodeExe with
  | .error msg => throw (IO.userError msg)
  | .ok r => return .str r.json.render

open Vnpm.Archive.PackageOrder

def ranks : IO Unit := do
  for reply in ["null", "{}", "[null]", "[[0,0]]", "[[0,0,0,0]]", "[[0,0,-1]]",
      "[[0,[],0]]", "[[false,0,0]]", "[[0,0,0.5]]", "[[0,0,\"0\"]]"] do
    let .ok obj := Json.parse reply 3 | throw (IO.userError s!"bad rank fixture {reply}")
    unless (applyReply .archive ["a"] obj).isNone do
      throw (IO.userError s!"accepted malformed collation reply {reply}")
  let .ok reply := Json.parse "[[0,0,1],[0,0,0]]" 3 |
    throw (IO.userError "could not parse rank matrix")
  unless applyReply .archive ["b","a"] reply == some ["a","b"] &&
      (applyReply .archive ([] : List String) .null).isNone &&
      applyReply .archive ([] : List String) (.arr []) == some [] do
    throw (IO.userError "collation reply decoding")
  let files := ["z","ä","a","a"]
  let complete := [[0,2,3],[0,1,2],[0,0,1],[0,0,1]]
  unless applyRanks .archive files complete == some ["a","a","ä","z"] &&
      applyRanks .report files [[0,0,2],[1,0,1],[1,0,1],[1,0,0]] == some ["z","a","ä","a"] &&
      applyRanks .workspace files [[0,0,2],[0,0,1],[0,0,0],[0,0,0]] == some ["a","a","ä","z"] &&
      (applyRanks .workspace files complete).isNone &&
      (applyRanks .workspace ["a"] [[1,0,0]]).isNone &&
      (applyRanks .workspace ["a"] [[0,0,1]]).isNone &&
      (applyRanks .workspace ["a"] []).isNone &&
      (applyRanks .archive files complete.tail).isNone &&
      (applyRanks .archive files (complete ++ [[0,0,0]])).isNone &&
      (applyRanks .archive files ([0,1,4] :: complete.tail)).isNone &&
      (applyRanks .archive files ([0,4,2] :: complete.tail)).isNone &&
      (applyRanks .report files ([2,0,1] :: complete.tail)).isNone &&
      (applyRanks .report ["a"] [[0,1,0]]).isNone &&
      (applyRanks .archive ["a"] [[0,0]]).isNone do
    throw (IO.userError "invalid collation ranks, bounds, counts or stability")
  let .error _ ← Runtime.PackageOrder.order "" .archive ["é","a"] id |
    throw (IO.userError "Unicode collation without Node accepted")
  let .error _ ← Runtime.PackageOrder.order "" .workspace ["p/ñ","p/a"] id |
    throw (IO.userError "Unicode workspace collation without Node accepted")

def run : IO Unit := do
  ranks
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
