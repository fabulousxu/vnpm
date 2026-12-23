import Vnpm.Api.Archive
import Vnpm.Api.ArbHash
import Vnpm.Api.ArbBinFile
import Vnpm.Api.PublishProof
import Vnpm.Api.DiffCompare
import Vnpm.Runtime.DiffInstalled
import Vnpm.Api.PackDigest
import Vnpm.Api.PackReceipt
import Vnpm.Api.PackClaims
import Vnpm.Runtime.ApiPack
import Vnpm.Runtime.ApiStore
import Vnpm.Runtime.ApiGit
import Vnpm.Runtime.ApiIdealExtract
import Vnpm.Runtime.Archive
import Vnpm.Runtime.Digest

namespace Vnpm.Runtime.ApiWire

open Vnpm.Api Wire

def verifyBytes (claim : Option String) (body : ByteArray) : IO Reply := do
  match Api.Archive.algorithm claim with
  | .error e => return .error e
  | .ok alg => return Api.Archive.checked claim body (← measure alg body)

def publication (data : Json) (body : ByteArray) (bundle : Option Json) : IO Reply := do
  match Submission.plan data with
  | .error e => return .error e
  | .ok p =>
    if !Submission.fits Runtime.Archive.limit body.size then return .error tooLarge
    match ← Runtime.Archive.read body with
    | .error message => return .error {code := "TAR_BAD_ARCHIVE",message}
    | .ok entries =>
      let make := match bundle with
        | none => Submission.compose p
        | some doc => PublishProof.attach p doc
      return make body (← digest .sha1 body) (← digest .sha512 body) entries.toList

def dispatch (method : String) (data : Json) (body : ByteArray) : IO Reply := do
  match method, data with
  | "arb.repairBin", .null => return ArbBinFile.repairBody body
  | "arb.repairBin", _ => return .error invalid
  | "arb.idealExtract", _ => ApiIdealExtract.extract data body
  | "arb.idealArchive", .null => return ArbIdealFetch.archive (← Runtime.Archive.read body)
  | "arb.gitManifest", .arr [.str "pack.gitStore",input] => ApiGit.store input body true
  | "arb.gitManifest", .arr [.str "pack.gitNetwork",input] => ApiGit.network input body true
  | "arb.patchIntegrity", .null => return .ok {metadata := .str (← measure .sha512 body).render}
  | "arb.hashFile", _ =>
    match ArbHash.input data body with
    | .error e => return .error e
    | .ok raw => return .ok {metadata := .str (← measure .sha512 raw).render}
  | "publish.prepare", _ => publication data body none
  | "publish.subject", .arr [fields,.bool generate,.bool supplied,.bool offline] =>
    match Submission.plan fields with
    | .error e => return .error e
    | .ok p => return PublishProof.start p (← digest .sha512 body) generate supplied offline
  | "publish.subject", _ => return .error invalid
  | "publish.attach", .arr [fields,bundle] => publication fields body (some bundle)
  | "publish.attach", _ => return .error invalid
  | "diff.compare", _ =>
    match DiffCompare.read body data with
    | .error e => return .error e
    | .ok job => DiffCompare.run Runtime.Archive.gunzip job
  | "diff.installed", _ => DiffInstalled.archive data body
  | "diff.untar", _ =>
    match DiffFiles.rules data with
    | .error e => return .error e
    | .ok filters => return DiffFiles.reply filters (← Runtime.Archive.gunzip body)
  | "pack.inspect", .null =>
    return PackReceipt.inspect (← Runtime.Archive.manifest body) (← measure .sha512 body)
  | "pack.release", .str receipt =>
    return PackReceipt.release receipt body (← measure .sha512 body)
  | "pack.inspect", _ | "pack.release", _ => return .error invalid
  | "pack.verify", _ =>
    match PackDigest.plan data with
    | .error e => return .error e
    | .ok p => return PackDigest.check p body (← p.measure.mapM (measure · body))
  | "pack.seal", _ =>
    match PackClaims.plan data with
    | .error e => return .error e
    | .ok p => return PackClaims.release p body (← p.measurements.mapM (measure · body))
  | "pack.record", _ => ApiStore.record data body
  | "pack.save", _ => ApiStore.save data body
  | "pack.cached", _ => ApiStore.read data body
  | "pack.gitFallback", _ => ApiGit.fallback data body
  | "pack.gitNetwork", _ => ApiGit.network data body
  | "pack.gitStore", _ => ApiGit.store data body
  | "pack.gitArchive", _ => ApiGit.hosted data body
  | "pack.tar", _ => ApiPack.tar data body
  | "archive.verify", .null => verifyBytes none body
  | "archive.verify", .str sri => verifyBytes (some sri) body
  | "archive.verify", _ => return .error invalid
  | "archive.manifest", .null =>
    match ← Runtime.Archive.manifest body with
    | .ok pkg => return .ok {metadata := pkg}
    | .error message => return .error {message, code := "TAR_BAD_ARCHIVE"}
  | "archive.manifest", _ => return .error invalid
  | _, _ => return .error unknown

def read (stream : IO.FS.Stream) (size : Nat) : IO ByteArray := do
  let mut raw := ByteArray.empty
  for _ in [:size] do
    if size ≤ raw.size then break
    let chunk ← stream.read (min 65536 (size - raw.size)).toUSize
    if chunk.isEmpty then break
    raw := raw ++ chunk
  return raw

def receive (stream : IO.FS.Stream) : IO Reply := do
  let .ok sizes := parse (← read stream 8).toList | return .error invalid
  if let .error e := bounded Runtime.Archive.limit sizes then return .error e
  let metadata ← read stream sizes.json
  let body ← read stream sizes.body
  match check sizes metadata body (← stream.read 1) with
  | .error e => return .error e
  | .ok (method,data) => dispatch method data body

def main : IO UInt32 := do
  let parts := outgoing Runtime.Archive.limit (← receive (← IO.getStdin))
  let stdout ← IO.getStdout
  stdout.write (header ⟨parts.metadata.size,parts.body.size⟩).toByteArray
  stdout.write parts.metadata
  stdout.write parts.body
  stdout.flush
  return 0

end Vnpm.Runtime.ApiWire
