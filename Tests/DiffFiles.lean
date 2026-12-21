import Lean.Data.Json
import Vnpm.Runtime.Archive
import Vnpm.Diff.Files
import Vnpm.Data.Base64

namespace Tests.DiffFiles

open Vnpm

def decode (raw : String) : Lean.Json := Id.run do
  let some bytes := Binary.decode64 raw | return .null
  return .str (Utf8.decode bytes)

private def entry (f : Option Diff.File) : Lean.Json :=
  match f with
  | none => .null
  | some file => Lean.toJson [file.content, file.mode]

def check (raw : String) : IO Lean.Json := do
  let .ok (.arr [.arr paths, .str a, .str b]) := Json.parse raw | throw (IO.userError "bad file input")
  let filters := (paths.filterMap Json.string?).map Diff.filterFor
  let read := fun data => do
    let some bytes := Binary.decode64 data | throw (IO.userError "bad archive encoding")
    let .ok items ← Runtime.Archive.read bytes | throw (IO.userError "bad tarball")
    pure (Diff.index items.toList filters)
  let pairs := Diff.pairs (← read a) (← read b)
  return .arr <| pairs.toArray.map fun file => .arr #[.str file.name, entry file.a, entry file.b]

def run : IO Unit := do
  for (query, name, included) in [("lib", "package/lib/file", true), ("*.js", "package/.x.js", false),
      ("**/*.js", "pkg/lib/index.js", true), ("./src/", "package/src/x", true),
      ("a/b.js", "other/a/b.js", false), ("src/*.txt", "package/src/sub/a.txt", false)] do
    unless (Diff.filterFor query).accept name == included do throw (IO.userError s!"filter {query} on {name}")
  unless Utf8.decode (ByteArray.mk #[0xe0,0x80,0x80,0xe1,0x80,0x41,0xf0,0x90]) == "����A�" do
    throw (IO.userError "maximal malformed subparts")
  IO.println "Diff glob, path prefix and invalid UTF-8 checks passed."

end Tests.DiffFiles
