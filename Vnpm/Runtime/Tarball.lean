import Vnpm.Registry.Download
import Vnpm.Runtime.CacheRepair
import Vnpm.Archive.Content
import Vnpm.Runtime.Archive
import Vnpm.Runtime.RegistryManifest
import Vnpm.CLI.PackageError

namespace Vnpm.Runtime.HttpClient

open CLI Config Vnpm.Archive System

def warnTar (cfg : Layers) (key msg : String) : String :=
  logLines cfg "warn" (paint cfg.logColor "94" "39" key ++ " " ++ msg)

def retryWarning (cfg : Layers) (origin : String) (sri : Option String := none) : String :=
  warnTar cfg "tarball" ("tarball data for " ++ origin ++ " (" ++ sri.getD "null" ++
    ") seems to be corrupted. Trying again.")

def tarError (result : CLI.Result) (notice : String) (code := "") (message := "") : PackageError :=
  {code, message, notice, result := {result with stderr := notice ++ result.stderr}}

def Client.prepareArchive (cl : Client) : IO Unit := do
  DiskCache.prepare cl.cachePath
  let _ ← DiskCache.directory cl.cachePath ["tmp"] true

def Client.fileTarball (cl : Client) (file : Package.Spec.Local) (expected : Option String := none)
    (label : Option String := none) (extracting := false) : IO (Except PackageError Tarball) := do
  let cfg := cl.cfg
  let path := FilePath.mk file.fetch
  let mut notice := ""
  for attempt in [:2] do
    match ← path.metadata.toBaseIO with
    | .error (.noFileOrDirectory ..) => notice := notice ++ retryWarning cfg (label.getD file.save) expected
    | .error e => return .error (tarError (commandError cfg "" e.toString) notice)
    | .ok stat =>
      if stat.type == .dir then return .error (tarError (CLI.PackageError.directory cfg false) notice
        "EISDIR" "EISDIR: illegal operation on a directory, read")
      if stat.type != .file || stat.byteSize.toNat > Archive.limit then
        return .error (tarError (commandError cfg "EFBIG" "Expected a bounded regular archive file") notice)
      let data ← IO.FS.readBinFile path
      if data.isEmpty then
        let msg := "Cache input stream was empty"
        if extracting then
          notice := notice ++ warnTar cfg "tar" "TAR_BAD_ARCHIVE: Unrecognized archive format"
        return .error (tarError (commandError cfg "ENODATA" msg) notice "ENODATA" msg)
      if extracting then cl.prepareArchive
      let mut verified := none
      if expected.isSome then
        let actual ← measure (Registry.Download.algorithm expected) data
        match Vnpm.Archive.capture expected data actual with
        | .ok val => verified := some val
        | .error e =>
          notice := notice ++ retryWarning cfg (label.getD file.save) expected
          -- The extraction stream also reports a short, uncompressed header.
          -- Do not decode the unverified payload to obtain that diagnostic.
          if extracting && data.size < Vnpm.Archive.Tar.block &&
              !(data[0]? == some 31 && data[1]? == some 139) then
            notice := notice ++ warnTar cfg "tar" "TAR_BAD_ARCHIVE: Unrecognized archive format"
          if attempt == 0 then continue
          let cacheDigest ← if extracting && actual.alg != .sha512 then some <$> measure .sha512 data
            else pure none
          let err := Registry.Download.failure expected actual data.size e cacheDigest
          return .error (tarError (commandError cfg err.code err.message) notice err.code err.message)
      let h ← DiskCache.store cl.cachePath data
      let payload := verified.getD (.measured data h)
      let entry : Cache.Entry := {
        key := "pacote:tarball:" ++ file.save, integrity := Registry.Download.indexIntegrity h payload.hash,
        time := ← DiskCache.clock, size := some data.size}
      DiskCache.insert cl.cachePath entry
      return .ok ⟨payload, file.fetch, file.save, notice⟩
  return .error (tarError (CLI.PackageError.missing cfg file.fetch false) notice
    "ENOENT" ("ENOENT: no such file or directory, open '" ++ file.fetch ++ "'"))

def Client.readArchive (cl : Client) (t : Tarball) (asDocument : Bool) (reported := true) :
    IO (Except PackageError Packument) := do
  match ← Archive.manifest t.payload.data with
  | .ok pkg =>
    let data := if asDocument then t.document (cl.cfg.string "tag") pkg reported else t.manifest pkg
    return .ok ⟨data, t.notice⟩
  | .error reason =>
    let msg := match reason with
      | "invalid tar header" | "truncated tar entry" => "TAR_BAD_ARCHIVE: Unrecognized archive format"
      | _ => "TAR_BAD_ARCHIVE: " ++ reason
    let notice := t.notice ++ warnTar cl.cfg "tar" msg
    return .error (tarError (commandError cl.cfg "TAR_BAD_ARCHIVE" msg) notice "TAR_BAD_ARCHIVE" msg)

def Client.fileManifest (cl : Client) (file : Package.Spec.Local) (asDocument := false)
    (expected : Option String := none) (label : Option String := none) : IO (Except PackageError Packument) := do
  cl.prepareArchive
  match ← cl.fileTarball file expected label with
  | .error e =>
    if e.code != "ENODATA" then return .error e
    let msg := warnTar cl.cfg "tar" "TAR_BAD_ARCHIVE: Unrecognized archive format"
    return .error {e with notice := msg ++ e.notice, result.stderr := msg ++ e.result.stderr}
  | .ok t =>
    let result ← cl.readArchive t asDocument
    if !asDocument && t.payload.hash.alg != .sha512 then
      let h ← measure .sha512 t.payload.data
      let sri := Integrity.render [t.payload.hash,h]
      return result.map fun doc => {doc with data := doc.data.set "_integrity" (.str sri)}
    return result


open Registry

def Client.downloadWithCache (cl : Client) (target : Download.Target) (localIntegrity : Option String := none)
    (independent : List String := []) (initialMiss := false) :
    IO (Except PackageError (Tarball × Bool)) := do
  let cfg := cl.cfg
  let req := target.request
  let cacheAlgorithm := Download.algorithm target.expected
  -- A registry-derived remote diff sends the normal remote request, but
  -- must still verify its registry-provided digest before any cache write.
  let target := {target with expected := target.expected.orElse (fun _ => localIntegrity)}
  let mut notice := ""
  for attempt in [:2] do
    let started ← cl.started
    let result ← cl.receiveWithState req (initialMiss := initialMiss && attempt == 0)
    if let .ok (r,state) := result then
      if r.status != 200 then cl.completed "GET" r started state
    let mut response := result.map Prod.fst
    if let .ok res := response then
      if res.status >= 400 then response := .ok (← cl.forDisplay res)
    let r ← match RegistryError.check cfg req response with
      | .ok r => pure r
      | .error err =>
        let header := (response.toOption.map (RegistryError.notice cfg)).getD ""
        let (code, message) := match response with
          | .ok r => ((RegistryError.cause r).code, (RegistryError.cause r).message)
          | .error e => (e.code, e.message)
        let error := tarError err notice code message
        return .error {error with notice := notice ++ header, status := response.toOption.map (·.status)}
    if r.status != 200 then
      return .error (tarError (commandError cfg "EINVALIDRESPONSE" "Unexpected tarball response") notice)
    let alg := Download.algorithm target.expected
    let actual ← measure alg r.body
    match Vnpm.Archive.capture target.expected r.body actual with
    | .error cause =>
      if let some emit := cl.report then
        emit (FetchLog.attempt "GET" r.url r.attempts cause.code)
        let msg := "tarball tarball data for " ++ target.origin ++ " (" ++ target.expected.getD "null" ++
          ") seems to be corrupted. Trying again."
        emit (.warning (Config.redact msg))
      if let .arborist _ := cl.profile then
        -- A failed online refresh can find a bad file even though
        -- --prefer-online bypassed the initial cache stream. Recheck it
        -- locally, never discard a valid copy due to an HTTP response.
        if let some claim := target.expected then CacheRepair.discard cl.cachePath claim
      notice := notice ++ retryWarning cfg target.origin target.expected
      if attempt == 0 then continue
      let err := Download.failure target.expected actual r.body.size cause
      let problem := tarError (commandError cfg err.code err.message) notice err.code err.message
      return .error {problem with mismatch := target.expected.map (·,actual)}
    | .ok payload =>
      if let .ok (_,state) := result then cl.completed "GET" r started state
      -- When a lock and a newly recovered manifest provide distinct
      -- claims, checking only the strongest algorithm of the union could
      -- lose the lock's constraint. Check each before storing any bytes.
      let mut delivered := payload
      for claim in independent.reverse do
        if Integrity.matchesDigest (Integrity.parse claim) actual then
          delivered := payload
          continue
        match ← verify claim r.body with
        | .ok verified => delivered := .checked verified
        | .error e => return .error (tarError (commandError cfg e.code e.message) notice e.code e.message)
      let saved ← cl.save req r cacheAlgorithm
      notice := notice ++ RegistryError.notice cfg (← cl.forDisplay saved)
      if target.cacheTarball then
        cl.prepareArchive
        let stored ← DiskCache.store cl.cachePath payload.data
        let entry : Cache.Entry := {
          key := "pacote:tarball:" ++ target.origin
          integrity := Download.indexIntegrity stored payload.hash
          time := ← DiskCache.clock, size := some payload.data.size}
        DiskCache.insert cl.cachePath entry
      let cache := saved.cached || (saved.headers.lookup "x-local-cache").isSome
      return .ok (⟨delivered, req.url, target.origin, notice⟩, cache)
  return .error (tarError (commandError cfg "EINTEGRITY" "No valid tarball") notice)

def Client.download (cl : Client) (target : Download.Target) (localIntegrity : Option String := none)
    (independent : List String := []) (initialMiss := false) :
    IO (Except PackageError Tarball) := do
  return (← cl.downloadWithCache target localIntegrity independent initialMiss).map Prod.fst

private def Client.remoteWithCache (cl : Client) (spec : Package.Spec.Result) (raw : String) :
    IO (Except PackageError (Tarball × Bool)) := do
  match Download.remote cl.cfg spec raw with
  | .ok target => cl.downloadWithCache target
  | .error err => return .error {result := commandError cl.cfg err.code err.message}

def Client.remoteTarball (cl : Client) (spec : Package.Spec.Result) (raw : String) :
    IO (Except PackageError Tarball) := do
  return (← cl.remoteWithCache spec raw).map Prod.fst

def Client.remoteManifest (cl : Client) (spec : Package.Spec.Result) (raw : String) (asDocument := false) :
    IO (Except PackageError Packument) := do
  cl.prepareArchive
  match ← cl.remoteWithCache spec raw with
  | .error e => return .error e
  | .ok (t, cached) => cl.readArchive t asDocument cached

def Client.registryTarball (cl : Client) (target : Package.Spec.Request) (pkg : Json) :
    IO (Except PackageError Tarball) := do
  match Download.registry cl.cfg target pkg with
  | .error err => return .error {result := commandError cl.cfg err.code err.message}
  | .ok request => cl.download request

end Vnpm.Runtime.HttpClient
