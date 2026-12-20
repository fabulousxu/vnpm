import Vnpm.Runtime.Extension
import Vnpm.Runtime.Digest

namespace Vnpm.Runtime.Extension

open Graph.Extension Config

def discover (root file : String) : IO (Except Lockfile.Error (Option String)) := do
  match plan root {file} with
  | .error e => return .error e
  | .ok .disabled => return .ok none
  | .ok (.explicit path) =>
    if ← (System.FilePath.mk path).pathExists then return .ok (some path)
    return .error (invalid file "was not found")
  | .ok .defaults =>
    let mjs ← (System.FilePath.mk root / ".npm-extension.mjs").pathExists
    let cjs ← (System.FilePath.mk root / ".npm-extension.cjs").pathExists
    return choose root mjs cjs

/-- ci hashes raw bytes, even with ignore-extension. Do not load the
    module and do not follow an extension path out of the project. -/
def fingerprint (root file : String) : IO (Except Lockfile.Error (Option String)) := do
  let result ← discover root file
  let .ok (some path) := result | return result
  let real ← IO.FS.realPath path
  let base ← IO.FS.realPath root
  if !real.toString.startsWith (base.toString ++ "/") then
    return .error (invalid file "must resolve inside the project root")
  let info ← real.symlinkMetadata
  if info.type != .file || info.byteSize > 67108864 then
    return .error (invalid file "must be a regular file of at most 64 MiB")
  let format := if path.endsWith ".mjs" then "mjs" else "cjs"
  let raw ← IO.FS.readBinFile real
  let digest ← measure .sha512 (("npm-extension:v1:" ++ format ++ "\n").toUTF8 ++ raw)
  return .ok (some digest.render)

end Vnpm.Runtime.Extension
