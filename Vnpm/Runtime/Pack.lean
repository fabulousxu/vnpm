import Vnpm.Archive.Pack
import Vnpm.Runtime.Archive
import Vnpm.Runtime.Packlist

namespace Vnpm.Runtime.Pack

open Vnpm.Archive

structure Directory where
  entries : Array Entry
  warnings : List (String × String) := []

/-- Lean's POSIX metadata omits permission bits. Query only octal modes,
    without a shell, in batches small enough to stay below ARG_MAX. -/
def modes (root : System.FilePath) (names : List String) : IO (Array Nat) := do
  let mut result := #[]
  let mut todo := names
  for _ in [:(names.length + 127) / 128] do
    let batch := todo.take 128
    let out ← IO.Process.output {
      cmd := "/usr/bin/stat", args := #["--format=%a", "--"] ++ batch.toArray,
      cwd := some root, inheritEnv := false}
    unless out.exitCode == 0 do throw (IO.userError out.stderr)
    let values := (out.stdout.splitOn "\n").dropLast
    unless values.length == batch.length do throw (IO.userError "stat result count")
    for mode in values do
      let some bits := Tar.number mode.toUTF8 0 mode.length | throw (IO.userError "invalid file mode")
      result := result.push bits
    todo := todo.drop batch.length
  return result

def checkFile (root : System.FilePath) (path : Path) : IO Nat := do
  let mut dir := root
  for name in path.parts.dropLast do
    dir := dir / name
    unless (← dir.symlinkMetadata).type == .dir do throw (IO.userError "unsafe directory in package")
  let stat ← (root / path.text).symlinkMetadata
  unless stat.type == .file do throw (IO.userError "unsupported package member")
  return stat.byteSize.toNat

def collect (root : System.FilePath) (pkg : Json) (names : List String)
    (doc : Option Package.Document := none) : IO (Except String (Array Entry)) := do
  if !names.all (fun name => safePath (name.splitOn "/")) then return .error "invalid package path"
  let attributes ← modes root names
  let mut entries := #[]
  let mut size := 1024
  for name in names, mode in attributes do
    let .ok e := Pack.member pkg name mode ByteArray.empty | return .error "invalid package member"
    let fileSize ← checkFile root e.path
    if fileSize + size > Runtime.Archive.limit then return .error "archive exceeds input limit"
    let raw ← IO.FS.readBinFile (root / name)
    unless raw.size == fileSize do return .error "package file changed while packing"
    let mut payload := raw
    if name == "package.json" then
      if let some doc := doc then
        if raw != doc.raw.toUTF8 then return .error "manifest changed while packing"
        payload := Pack.stripManifest doc
    size := size + Tar.block + Tar.padded payload.size
    entries := entries.push {e with bytes := payload}
  return .ok entries

def directory (root : System.FilePath) (doc : Package.Document) (pkg : Json)
    (opts : Packlist.Options := {}) : IO (Except String Directory) := do
  if !(pkg.get "bundleDependencies").items.isEmpty then return .error "bundled dependencies are not yet supported"
  match ← Runtime.Packlist.read root pkg opts with
  | .error e => return .error e
  | .ok selection =>
    return (← collect root pkg selection.files (some doc)).map (⟨·, selection.warnings⟩)

/-- Compress only using the platform's zlib. npm uses the Node build of
    zlib, level 9, with the portable gzip OS byte set to 255. -/
def gzip (node : String) (bytes : ByteArray) : IO (Except String ByteArray) := do
  if node == (← IO.appPath).toString then return .error "Node executable not found"
  let script := "const z=require('node:zlib'),f=require('node:fs');" ++
    "const data=z.gzipSync(f.readFileSync(0),{level:9});data[9]=255;process.stdout.write(data)"
  let output ← IO.Process.binOutput {
    cmd := node, args := #["--no-global-search-paths", "-e", script], inheritEnv := false
    env := #[("NODE_DISABLE_COMPILE_CACHE", some "1")]} (some bytes)
  if output.exitCode != 0 then return .error "gzip compression failed"
  match ← Runtime.Archive.gunzip output.stdout with
  | .error e => return .error e
  | .ok decoded =>
    if decoded != bytes then return .error "gzip round trip failed"
    return .ok output.stdout

def tarball (node : String) (files : Array Entry) : IO (Except String ByteArray) := do
  match Writer.write files Runtime.Archive.limit with
  | .error e => return .error e
  | .ok data => gzip node data

end Vnpm.Runtime.Pack
