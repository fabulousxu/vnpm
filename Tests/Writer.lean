import Lean.Data.Json
import Vnpm.Runtime.Pack
import Vnpm.Data.Base64

namespace Tests.Writer

open Vnpm Vnpm.Archive

def probe (input : String) : IO Lean.Json := do
  let .ok obj := Json.parse input | throw (IO.userError "bad tar writer input")
  let root := System.FilePath.mk (obj.text "dir")
  let name := root / "package.json"
  let .ok doc := Package.decode name.toString (← IO.FS.readFile name) |
    throw (IO.userError "invalid writer manifest")
  let pkg := Package.Normalize.withBins doc.content
  match ← Runtime.Pack.directory root doc pkg with
  | .error err => return .str err
  | .ok folder =>
    match ← Runtime.Pack.tarball (obj.text "node") folder.entries with
    | .error err => return .str err
    | .ok data => return .str (Binary.base64 data)

def run : IO Unit := do
  let name := "lib/" ++ String.ofList (List.replicate 118 '文') ++ ".js"
  let bytes := ByteArray.mk #[0, 255, 0, 1, 2, 3, 4]
  let .ok file := Pack.member (.obj []) name 0o666 bytes | throw (IO.userError "member")
  let .ok tar := Writer.write #[file] | throw (IO.userError "writing PAX tarball")
  let .ok parsed := Tar.read tar | throw (IO.userError "reading PAX tarball")
  unless parsed.size == 1 && parsed[0]?.any (fun f =>
      f.path.text == name && f.mode == 0o644 && f.bytes == bytes) && tar.size % 512 == 0 do
    throw (IO.userError "tarball paths, padding or modes")
  unless !(Writer.write #[file] (tar.size - 1)).isOk && !(Writer.write #[{file with directory := true}]).isOk &&
      !(Pack.member .null "../file" 0o644 bytes).isOk do
    throw (IO.userError "invalid archive accepted")
  let raw := "{\r\n\t\"name\": \"p\",\r\n\t\"patchedDependencies\": {}\r\n}\r\n"
  let .ok doc := Package.decode "package.json" raw | throw (IO.userError "manifest decode")
  unless Pack.stripManifest doc == "{\r\n\t\"name\": \"p\"\r\n}\r\n".toUTF8 do
    throw (IO.userError "patchedDependencies stripping or manifest layout")
  IO.println "Tar writer PAX round trips, modes, limits and patch stripping passed."

end Tests.Writer
