import Vnpm.Registry.Download
import Vnpm.Runtime.Digest

namespace Tests.Integrity

open Vnpm Vnpm.Integrity

private def backends : IO Unit := do
  let large := Id.run do
    let mut buf := ByteArray.emptyWithCapacity (1024 * 1024)
    for i in [:1024 * 1024] do
      buf := buf.push (UInt8.ofNat (i * 101 + i / 17))
    return buf
  for sample in [ByteArray.empty, ⟨#[0, 255, 128, 1, 0]⟩, large] do
    let tasks ← algorithms.mapM fun alg =>
      IO.asTask (prio := .dedicated) (Runtime.digest alg sample)
    for alg in algorithms, job in tasks do
      let result ← IO.wait job
      let .ok bytes := result | throw (IO.userError ("digest task failed: " ++ alg.label))
      let expected ← Runtime.Digest.isolated alg sample
      unless bytes == expected && bytes.size == alg.bytes do
        throw (IO.userError ("digest backend mismatch: " ++ alg.label))
      for invalid in [ByteArray.empty, bytes.extract 1 bytes.size, bytes.push 0] do
        if (Runtime.Digest.checked alg invalid).isOk then
          throw (IO.userError ("invalid digest size accepted: " ++ alg.label))

def run : IO Unit := do
  backends
  -- ssri.checkData: byte streams, multiple algorithms, error precedence and noncanonical encoding.
  let data := "abc".toUTF8
  let sri := "sha256-ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0="
  let .ok v ← Runtime.verify sri data | throw (IO.userError "digest verification")
  unless v.data == data && v.measured.render == sri do throw (IO.userError "checked bytes")
  let .error mismatch ← Runtime.verify (sri ++ " sha512-WRONG") data |
    throw (IO.userError "weaker digest overrode strongest digest")
  let .error size ← Runtime.verify sri ByteArray.empty (some 3) |
    throw (IO.userError "unexpected size accepted")
  unless size.code == "EBADSIZE" && mismatch.code == "EINTEGRITY" &&
      (Binary.decode64 "YWJj").isSome && (Binary.decode64 "AB==").isNone &&
      (Binary.decode64 "??").isNone do throw (IO.userError "size or encoding")
  let .ok (.checked checked) := Vnpm.Archive.capture (some sri) data v.measured |
    throw (IO.userError "archive did not verify explicit claim")
  unless checked.data == data && checked.expected == parse sri &&
      !(Vnpm.Archive.capture (some (sri ++ " sha512-WRONG")) data v.measured).isOk do
    throw (IO.userError "archive integrity gate")
  let .ok (.measured _ _) := Vnpm.Archive.capture none data v.measured |
    throw (IO.userError "computed hash is not an external claim")
  let registry := Config.Layers.set {} .cli {bindings := [("registry", .text "https://mirror.invalid/sub/")]}
  let .ok mirrored := Registry.Download.replaceHost registry "https://registry.npmjs.org/p/-/p.tgz?x" |
    throw (IO.userError "mirror selection")
  unless mirrored == "https://mirror.invalid/p/-/p.tgz" &&
      !(Registry.Download.replaceHost registry "file:///etc/invalid").isOk &&
      !(Registry.Download.replaceHost registry "https://name@registry.invalid/p").isOk do
    throw (IO.userError "tarball origin")
  IO.println "Package integrity, measured content, algorithm priority and error checks passed."

end Tests.Integrity
