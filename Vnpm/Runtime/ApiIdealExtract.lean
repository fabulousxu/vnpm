import Vnpm.Api.ArbIdealExtract
import Vnpm.Api.ArbIdealFetch
import Vnpm.Runtime.ApiStore
import Vnpm.Runtime.Extract
import Vnpm.Runtime.Pack

namespace Vnpm.Runtime.ApiIdealExtract

open Vnpm.Api ArbIdealExtract

def extract (data : Json) (bytes : ByteArray) : IO Wire.Reply := do
  let path ← IO.Process.getCurrentDir
  let job ← match input path.toString data with
    | .error e => return .error e
    | .ok j => pure j
  let alg ← match Api.Archive.algorithm job.claim with
    | .error e => return .error e
    | .ok a => pure a
  let source ← match authorize job.claim bytes (← measure alg bytes) with
    | .error e => return .error e
    | .ok s => pure s
  try
    unless (← ApiStore.safeParents path.toString) && (← Pack.modes path ["."]) == #[0o700] do
      return .error unsafePath
    let processMask ← Extract.processMask
    let files ← Extract.decode source job.mask processMask job.forceBins
      job.gitIgnore job.minimum (fun entries => (ArbIdealFetch.readPackage entries).map Prod.fst)
    match files with
    | .error message => return .error {code := "TAR_BAD_ARCHIVE",message}
    | .ok bundle =>
      unless (← path.readDir).isEmpty do return .error unsafePath
      Extract.writeInto path bundle.files (some (directoryMode job.mask processMask))
      return .ok {metadata := .str source.payload.hash.render}
  catch e => return .error {code := "EIO",message := e.toString}

end Vnpm.Runtime.ApiIdealExtract
