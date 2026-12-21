import Vnpm.Api.PackFetch
import Vnpm.Runtime.Archive
import Vnpm.Runtime.PackOutput
import Vnpm.Runtime.ApiFunding
import Vnpm.Runtime.Cache

namespace Vnpm.Runtime.ApiStore

open Vnpm.Api PackStore

def failure (path : String) : PackOutput.Failure → Error
  | .missing => ApiFunding.fsError "ENOENT" (-2) "no such file or directory" "open" path
  | .notDir => ApiFunding.fsError "ENOTDIR" (-20) "not a directory" "open" path
  | .folder => ApiFunding.fsError "EISDIR" (-21) "illegal operation on a directory" "open" path
  | .unsafePath => {code := "EPACKUNSAFE",message := "Refusing unsafe pack destination: " ++ path}

/-- Validate existing ancestors, including those above a new cache.
    Assumes no concurrent path substitution during the operation. -/
def safeParents (dir : String) : IO Bool := do
  for path in (Config.Path.ancestors dir).reverse do
    match ← (System.FilePath.mk path).symlinkMetadata.toBaseIO with
    | .ok entry => if entry.type != .dir then return false
    | .error (.noFileOrDirectory ..) => return true
    | .error e => throw e
  return true

def perform (job : Job) : IO Wire.Reply := do
  match job.target with
  | .file dir name =>
    if let .error e ← PackOutput.place dir name job.payload.data then
      return .error (failure (Config.Path.absolute dir name.text) e)
  | .cache root key =>
    unless ← safeParents root do return .error (failure root .unsafePath)
    let _ ← DiskCache.put root key job.payload.data
  return .ok (report job)

def save (input : Json) (bytes : ByteArray) : IO Wire.Reply := do
  let .arr [spec,.str sri] := input | return .error invalid
  let dest ← match target spec with
    | .error e => return .error e
    | .ok t => pure t
  let alg ← match Api.Archive.algorithm (some sri) with
    | .error e => return .error e
    | .ok alg => pure alg
  match commit dest sri bytes (← measure alg bytes) with
  | .error e => return .error e
  | .ok job =>
    try perform job
    catch e => return .error {code := "EIO",message := e.toString}

def read (input : Json) (body : ByteArray) : IO Wire.Reply := do
  if !body.isEmpty then return .error invalid
  let .arr [.str root,.str sri] := input | return .error invalid
  if let .error e := location root then return .error e
  try
    unless ← safeParents root do return .error (failure root .unsafePath)
    match ← DiskCache.read root sri none (some Runtime.Archive.limit) with
    | .error e => return .error (Api.Archive.failure e)
    | .ok checked => return .ok ⟨.str checked.measured.render,checked.data⟩
  catch e => return .error {code := "EIO",message := e.toString}

/-- File and remote manifest readers use a temporary cache directory,
    even when content caching is not requested. No tar entry is written. -/
def beginCache (data : Json) : IO Result := do
  let .str root := data | return .error invalid
  if let .error e := location root then return .error e
  try
    unless ← safeParents root do return .error (failure root .unsafePath)
    DiskCache.prepare root
    let _ ← DiskCache.directory root ["tmp"] true
    return .ok .null
  catch e => return .error {code := "EIO",message := e.toString}

def record (input : Json) (bytes : ByteArray) : IO Wire.Reply := do
  let .arr [.str dir,.str origin,.str claim,measurements] := input | return .error invalid
  let (root,key) ← match cache dir origin with
    | .ok (.cache root key) => pure (root,key)
    | .ok _ => return .error invalid
    | .error e => return .error e
  let plan ← match PackDigest.plan measurements with
    | .error e => return .error e
    | .ok p => pure p
  let actual ← plan.measure.mapM (measure · bytes)
  if let .error e := PackDigest.check plan bytes actual then return .error e
  match PackFetch.record claim bytes actual with
  | .error e => return .error e
  | .ok item =>
    try
      unless ← safeParents root do return .error (failure root .unsafePath)
      let written ← DiskCache.store root item.payload.data item.primary.alg
      if written != item.primary then return .error (Api.Archive.failure Integrity.invalid)
      DiskCache.insert root {
        key, integrity := item.index, time := ← DiskCache.clock
        size := some item.payload.data.size}
      return .ok {metadata := .str item.index}
    catch e => return .error {code := "EIO",message := e.toString}

end Vnpm.Runtime.ApiStore
