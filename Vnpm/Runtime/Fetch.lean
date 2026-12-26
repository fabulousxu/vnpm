import Vnpm.Registry.ResponseCache
import Vnpm.Runtime.Http
import Vnpm.Runtime.Cache
import Vnpm.Runtime.Write

namespace Vnpm.Runtime.HttpClient

open Config Registry.Http Registry.ResponseCache System

def Client.preferOnline (cl : Client) : Client :=
  let cli := cl.cfg.atSource .cli
  let cfg := cl.cfg.set .cli {cli with bindings := ("prefer-online", .flag true) :: cli.bindings}
  {cl with cfg}

def Client.cachePath (cl : Client) :=
  match cl.profile with
  | .arborist dir => FilePath.mk dir
  | .npm => FilePath.mk (cl.cfg.string "cache") / "_cacache"

def repeatedURLs (urls : List String) (seen twice : Std.HashSet String := {}) : Std.HashSet String :=
  match urls with
  | [] => twice
  | url :: rest =>
    if seen.contains url then repeatedURLs rest seen (twice.insert url)
    else repeatedURLs rest (seen.insert url) twice

def Client.bucketMissing (client : Client) (url : String) : IO Bool := do
  let parts := Vnpm.Cache.bucket (← digest .sha256 (Vnpm.Cache.requestKey url).toUTF8)
  return (← DiskCache.pathFor client.cachePath parts).isNone

/-- Only URLs shared by concurrent transfers can be affected by an earlier
    write in this batch. Preserve pre-existing entries and avoid loading any
    response bodies or changing the index while taking the snapshot. -/
def Client.snapshotMisses (client : Client) (urls : List String) : IO (Std.HashSet String) := do
  let mut missing : Std.HashSet String := {}
  for url in repeatedURLs urls do
    if ← client.bucketMissing url then missing := missing.insert url
  return missing

/-- Like make-fetch-happen, compact older responses per negotiated variant,
    keeping different media types at the same URL in the shared bucket. -/
def lookup (root : FilePath) (req : Request) : IO (Option Cache.Entry) := do
  let key := Cache.requestKey req.url
  let parts := Cache.bucket (← digest .sha256 key.toUTF8)
  let some path ← DiskCache.pathFor root parts | return none
  let raw ← IO.FS.readFile path
  let rows ← DiskCache.readIndex path
  let kept := compact rows
  if rows.length != kept.length then
    let mut encoded := #[]
    for row in kept do
      let payload := row.encode.render
      let checksum := Binary.hex (← digest .sha1 payload.toUTF8)
      encoded := encoded.push (checksum ++ "\t" ++ payload)
    replaceFile path (some raw) ("\n" ++ String.intercalate "\n" encoded.toList) none
  return kept.reverse.find? (compatible req)

structure Stored where
  entry : Cache.Entry
  info : Json
  response : Response
  isFresh : Bool

private def invalidate (root : FilePath) (entry : Cache.Entry) (badDigest : Bool) : IO Unit := do
  if badDigest then
    if let [hash] := Integrity.parse entry.integrity then
      if let some parts := Cache.content hash then
        if let some path ← DiskCache.pathFor root parts then IO.FS.removeFile path
  let parts := Cache.bucket (← digest .sha256 entry.key.toUTF8)
  if let some path ← DiskCache.pathFor root parts then IO.FS.removeFile path

def cached (root : FilePath) (req : Request) : IO (Except Failure (Option Stored)) := do
  let some entry ← lookup root req | return .ok none
  let verified ← match ← DiskCache.read root entry.integrity with
    | .ok data => pure data
    | .error e =>
      if e.code == "ENOENT" || e.code == "EINTEGRITY" then invalidate root entry (e.code == "EINTEGRITY")
      return .error ⟨e.code, e.message⟩
  let info := entry.metadata.getD .null
  let headers := headersOf info "resHeaders" ++ [("content-length", toString verified.data.size)]
  let response : Response :=
    {url := req.url, status := 200, reason := "OK", headers,
     body := verified.data, cached := true}
  return .ok (some ⟨entry, info, response, fresh entry (← DiskCache.clock)⟩)

/-- Delay storing a new 200 response until the caller has validated
    the body. Revalidation only updates metadata for existing content. -/
def Client.receiveWithState (cl : Client) (req : Request) (anonymous := false)
    (initialMiss := false) :
    IO (Except Failure (Response × Registry.FetchLog.CacheState)) := do
  let send := fun input prior fresh =>
    if anonymous then cl.publicGet input prior fresh else cl.get input prior fresh
  let deliver := fun (r : Response) (state : Registry.FetchLog.CacheState) =>
    pure (Except.ok (ε := Failure) (r,state))
  if !req.cache then return (← send req none false).map (·, .none)
  let root := cl.cachePath
  -- Concurrent cold transfers in a reify batch cannot see each other's
  -- writes. Only suppress the lookup when the bucket was absent at launch.
  let prior ← match ← if initialMiss then pure (.ok none) else cached root req with
    | .ok saved => pure saved
    | .error e => return .error e
  let conditional := validators ((prior.map (·.response.headers)).getD [])
  let next := {req with headers := req.headers ++ conditional}
  let response ← send next (prior.map (·.response)) (prior.any (·.isFresh))
  match response with
  | .error failure =>
    if let some prev := prior then
      if ["ETIMEDOUT", "ECONNREFUSED", "ENOTFOUND", "ECONNRESET"].contains failure.code &&
          !(directives prev.response.headers).contains "must-revalidate" then return ← deliver prev.response .stale
    return .error failure
  | .ok r =>
    let state := Registry.FetchLog.cacheState req r prior.isSome (prior.any (·.isFresh))
    if r.cached then return ← deliver r state
    let time ← DiskCache.clock
    if r.status == 304 || prior.any (fun p => reuseOnError r.status p.entry time) then
      let some prev := prior | return .error ⟨"EINVALIDRESPONSE", "Unexpected 304 response"⟩
      let info := metadata req r (← DiskCache.clock) prev.info
      DiskCache.insert root {prev.entry with time := ← DiskCache.clock, metadata := some info}
      return ← deliver prev.response .revalidated
    deliver r state

def Client.receive (cl : Client) (req : Request) (anonymous := false) (initialMiss := false) : IO Outcome := do
  let started ← cl.started
  let result ← cl.receiveWithState req anonymous initialMiss
  if let .ok (r,state) := result then cl.completed "GET" r started state
  return result.map Prod.fst

def Client.save (cl : Client) (req : Request) (r : Response) (alg := Integrity.Algorithm.sha512) :
    IO Response := do
  if !storable req r then return r
  let req := {req with url := r.url}
  let info := metadata req r (← DiskCache.clock)
  let _ ← DiskCache.put cl.cachePath (Cache.requestKey req.url) r.body (some info) none alg
  return {r with headers := ("x-local-cache", cl.cachePath.toString) :: r.headers}

def Client.fetch (cl : Client) (req : Request) (initialMiss := false) : IO Outcome := do
  match ← cl.receive req (initialMiss := initialMiss) with
  | .error e => return .error e
  | .ok response => return .ok (← cl.save req response)

end Vnpm.Runtime.HttpClient
