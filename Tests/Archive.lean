import Vnpm.Runtime.Archive
import Vnpm.Data.Base64

namespace Tests.Archive

open Vnpm Vnpm.Archive

def run : IO Unit := do
  for name in ["/pkg/a", "../pkg/a", "pkg/../x", "pkg/a/../x", "pkg/s\\x", "pkg/a:b", "pkg/\x00"] do
    if (path name).isOk then throw (IO.userError "unsafe tar path was accepted")
  let .ok (some file) := path "package/./lib//a.js" | throw (IO.userError "safe tar path")
  unless file.text == "lib/a.js" && Tar.padded 0 == 0 && Tar.padded 513 == 1024 do
    throw (IO.userError "tar paths or block padding")
  let .ok info := Tar.pax "12 path=a/b\n10 size=3\n".toUTF8 | throw (IO.userError "PAX fields")
  unless info.name == some "a/b" && info.size == some 3 do throw (IO.userError "PAX values")
  for bad in ["0 path=a\n", "12 path=a/b", "a path=a/b\n", "10 size=x\n"] do
    if (Tar.pax bad.toUTF8).isOk then throw (IO.userError "invalid PAX record")
  let some compressed := Binary.decode64 "H4sIAAAAAAACA+3BMQEAAADCoNqLbwlPoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAPgb9sGV1MHUAAA==" |
    throw (IO.userError "gzip fixture")
  let .error msg ← Vnpm.Runtime.Archive.gunzip compressed 1000 | throw (IO.userError "gzip expansion limit")
  unless msg == "archive exceeds expanded size limit" do throw (IO.userError msg)
  let .ok data ← Vnpm.Runtime.Archive.gunzip compressed 30000 | throw (IO.userError "valid gzip")
  unless data.size == 30000 && data.data.all (· == 120) do throw (IO.userError "gzip byte mismatch")
  -- No partial output, including when the final member is corrupt.
  let both := compressed ++ compressed
  let .ok concat ← Runtime.Archive.gunzip both 60000 | throw (IO.userError "concatenated gzip")
  unless concat == data ++ data do throw (IO.userError "wrong member order")
  for input in [both ++ ⟨#[1]⟩, both.extract 0 (both.size - 1)] do
    let .error e ← Runtime.Archive.gunzip input 60000 | throw (IO.userError "invalid trailer")
    unless e == "invalid gzip stream" do throw (IO.userError e)
  let .error inputLimit ← Runtime.Archive.gunzip data 29999 | throw (IO.userError "raw input size")
  unless inputLimit == "archive exceeds input limit" do throw (IO.userError inputLimit)
  for status in [1, 2, 3, 4294967295] do
    if (Runtime.Archive.decoded 30000 status data).isOk then
      throw (IO.userError "backend failure accepted")
  if (Runtime.Archive.decoded 29999 0 data).isOk then
    throw (IO.userError "oversized backend result accepted")
  IO.println "Archive paths, PAX headers, block padding and gzip expansion limits passed."

end Tests.Archive
