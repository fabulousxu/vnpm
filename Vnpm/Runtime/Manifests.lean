import Vnpm.Runtime.Resolve
import Vnpm.Runtime.DocumentCache
import Vnpm.Api.ArbIdealTasks
import Vnpm.Api.ArbPackumentCache
import Vnpm.Registry.PickDetail
import Vnpm.Runtime.RegistryManifest
import Vnpm.Runtime.GitSource
import Vnpm.Runtime.Tarball
import Vnpm.Runtime.PackageFile
import Vnpm.Runtime.Trees
import Vnpm.Integrity.Recorded

namespace Vnpm.Runtime.Manifests

open CLI Config HttpClient Resolver

structure Diagnostic where
  error : Graph.Error
  result : CLI.Result
  packageId : Option String
  selection : Option Registry.Pick.Detail

/-- Cache only successful reads. Display information stays separate so
    optional failures can be pruned without printing a fatal error. -/
structure Journal where
  documents : Graph.Map Json := {}
  order : List DocumentCache.Slot := []
  disposed : Std.HashSet String := {}
  manifests : Graph.Map Json := {}
  failures : List Diagnostic := []
  measured : Graph.Map String := {}
  notices : String := ""

structure Session where
  client : Client
  now : Int
  journal : IO.Ref Journal
  avoid : Graph.Map String := {}

def start (client : Client) : IO Session :=
  return {client, now := ← DiskCache.clock, journal := ← IO.mkRef {}}

def Session.failure (s : Session) (e : Graph.Error) (details : CLI.Result) (notice := "")
    (packageId : Option String := none) (selection : Option Registry.Pick.Detail := none) :
    IO (Except Graph.Error Json) := do
  let err := if !notice.isEmpty && details.stderr.startsWith notice then
      {details with stderr := (details.stderr.drop notice.length).toString}
    else details
  s.journal.modify fun j =>
    {j with failures := ⟨e, err, packageId, selection⟩ :: j.failures, notices := j.notices ++ notice}
  return .error e

def Session.exception (s : Session) (e : HttpClient.PackageError) : IO (Except Graph.Error Json) := do
  let code := if !e.code.isEmpty then e.code else (e.status.map (fun n => "E" ++ toString n)).getD ""
  s.failure ⟨code, e.message⟩ e.result e.notice (e.missing.map Prod.snd)

def Session.diagnostic? (s : Session) (e : Graph.Error) : IO (Option Diagnostic) := do
  return (← s.journal.get).failures.find? (·.error == e)

def options (c : Client) (target : Package.Spec.Request) (now : Int) : Registry.Pick.Options :=
  Registry.ReleasePolicy.options c.cfg (target.name.getD "") now c.platform.node

def documentKey (cfg : Layers) (target : Package.Spec.Request) (full : Bool) : String :=
  (if full then "full:" else "corgi:") ++ (packumentRequest cfg target full).url

/-- Arborist's packument cache skips documents with unknown size or at
    least one million bytes. This admission rule is separate from both
    the per-spec manifest cache and HTTP cache-control. -/
def documentSize (doc : Json) : Nat :=
  match doc.get "_contentLength" with
  | .num ⟨.ofNat n, 0⟩ => n
  | _ => 0

def remember (docs : Graph.Map Json) (k : String) (doc : Json) : Graph.Map Json :=
  let n := documentSize doc
  if 0 < n ∧ n < Api.ArbPackumentCache.large then docs.insert k doc else docs.erase k

def Journal.touch (j : Journal) (key : String) : Journal :=
  {j with order := DocumentCache.touch j.order key}

def Journal.record (j : Journal) (heap : Nat) (key : String) (doc : Json) :
    (Bool × List String) × Journal :=
  let change := DocumentCache.plan heap j.order key (documentSize doc)
  let docs := change.removed.foldl (fun m k => m.erase k) j.documents
  let docs := if change.insert then remember docs key doc else docs.erase key
  let disposed := change.removed.foldl (fun s k => s.insert k) (j.disposed.erase key)
  ((j.disposed.contains key, change.removed),
    {j with documents := docs, order := change.order, disposed})

/-- A failed concurrent fetch may have been preceded by a successful one
    for the same key. Pacote deletes the earlier entry on this path. -/
def Journal.forget (j : Journal) (key : String) : Bool × Journal :=
  if j.documents.contains key then
    (true, {j with documents := j.documents.erase key, disposed := j.disposed.insert key,
                   order := j.order.filter (·.key != key)})
  else (false, j)

def Session.registry (s : Session) (target : Package.Spec.Request) (full : Bool) (snapshot : Journal)
    (initialMiss := false) :
    IO (Except Graph.Error Json) := do
  let c := s.client
  let opts ← localCutoff (options c target s.now)
  let opts := {opts with avoid := s.avoid[target.name.getD ""]?.getD ""}
  let full := full || opts.before.isSome
  let key := documentKey c.cfg target full
  let cached := snapshot.documents[key]?
  if let some emit := c.report then emit (Registry.FetchLog.lookup key cached.isSome)
  let doc ← match cached with
    | some doc =>
      s.journal.modify (·.touch key)
      pure doc
    | none =>
      match ← c.packument target full (respectCutoff := false) (initialMiss := initialMiss) with
      | .error e =>
        if ← s.journal.modifyGet (·.forget key) then
          if let some emit := c.report then emit (Registry.FetchLog.document key "dispose")
        return ← s.exception e
      | .ok packet =>
        let (disposed, removed) ← s.journal.modifyGet fun j =>
          let (events, next) := j.record c.heapLimit key packet.data
          (events, {next with notices := j.notices ++ packet.notice})
        if let some emit := c.report then
          emit (Registry.FetchLog.store key packet.data disposed)
          for victim in removed do emit (Registry.FetchLog.document victim "dispose")
        pure packet.data
  match Registry.Manifest.select target doc opts with
  | .error e =>
    s.failure ⟨e.code, e.message⟩ (selectionFailure c.cfg e)
      (selection := Registry.Pick.detail doc opts e)
  | .ok pkg => return .ok pkg

def Session.directory (s : Session) (dir : String) (link : Bool) : IO (Except Graph.Error Json) := do
  let (pkg, err) ← Actual.readManifest dir
  if link then return .ok pkg
  if let some e := err then
    let .error result ← readDocument s.client.cfg dir |
      return ← s.failure e (commandError s.client.cfg e.code e.message)
    return ← s.failure e result
  -- An empty string is a real edge key. For a global directory request,
  -- Arborist uses the link's folder as the physical name. A missing name
  -- instead makes the explicit edge undefined and fails at diff time.
  let pkg := if s.client.cfg.isGlobal && pkg.get? "name" == some (.str "") then
      pkg.set "name" (.str (Workspaces.folderName dir))
    else pkg
  return .ok (pkg.set "_resolved" (.str ("file:" ++ dir)))

/-- A no-store response has no cache integrity event in pacote. Retain
    the measured digest locally for the later install even in that case. -/
def Session.remote (s : Session) (spec : Package.Spec.Result) (url : String) (expected : Option String) :
    IO (Except HttpClient.PackageError Packument) := do
  let c := s.client
  c.prepareArchive
  let target ← match Registry.Download.remote c.cfg spec url with
    | .ok target => pure target
    | .error e => return .error {
        code := e.code, message := e.message, result := commandError c.cfg e.code e.message}
  match ← c.downloadWithCache {target with expected, origin := spec.format} with
  | .error e => return .error e
  | .ok (tar, cached) =>
    s.journal.modify fun j => {j with measured := j.measured.insert tar.resolved tar.payload.hash.render}
    return (← c.readArchive tar false).map fun p =>
      if cached || expected.isSome then p else {p with data := p.data.erase "_integrity"}

def Session.read (s : Session) (q : Candidate.Request) (snapshot : Journal) (initialMiss := false) :
    IO (Except Graph.Error Json) := do
  let spec := q.spec
  let c := s.client
  let expected := q.hint.bind (·.integrity)
  if expected.any (fun sri => (Integrity.parse sri).isEmpty) then
    let e := Integrity.invalid
    return ← s.failure ⟨e.code, e.message⟩ (commandError c.cfg e.code e.message)
  if let some (target, _) := spec.registryTarget? then
    let result ← s.registry target q.full snapshot initialMiss
    let .ok pkg := result | return result
    let some sri := expected | return result
    match Integrity.combine (Integrity.parse sri) (Integrity.parse (pkg.text "_integrity")) with
    | .error e => return ← s.failure ⟨e.code,e.message⟩ (commandError c.cfg e.code e.message)
    | .ok combined => return .ok (pkg.set "_integrity" (.str (Integrity.render combined)))
  let packet ← match spec.source with
    | .path file =>
      if !file.archive then return ← s.directory file.fetch q.link
      c.fileManifest file (expected := expected) (label := some spec.format)
    | .remote url => s.remote spec url expected
    | .git git => c.gitManifest spec q.root (bindDirectory := Package.GitSource.bindDirectory git.attrs)
    | _ => return .error ⟨"EINVALIDSPEC", "Not a registry or external source"⟩
  match packet with
  | .error e => s.exception e
  | .ok packet =>
    s.journal.modify fun j => {j with notices := j.notices ++ packet.notice}
    let data := if spec.type == "file" then
        packet.data.set "_resolved" (.str ("file:" ++ packet.data.text "_resolved"))
      else packet.data
    return .ok data

inductive Action where
  | refuse (denial : Registry.SourcePolicy.Denial)
  | reuse (manifest : Json)
  | load

def cacheKey (spec : Package.Spec.Result) : String :=
  if spec.registry then spec.request.raw
  else spec.type ++ ":" ++ spec.fetch?.getD spec.format ++ ":" ++ spec.format

def key (q : Candidate.Request) :=
  cacheKey q.spec ++ ((q.hint.bind (·.integrity)).map ("\x00" ++ ·)).getD ""

/-- Policy is checked even for links and cached entries. The root status
    belongs to the requesting edge, not to the cached package. -/
def action (cfg : Layers) (q : Candidate.Request) (j : Journal) : Action :=
  match Registry.SourcePolicy.check cfg q.spec q.root with
  | some reason => .refuse reason
  | none =>
    if q.link || !q.full then .load
    else match j.manifests[key q]? with
      | some doc => .reuse doc
      | none => .load

def pinned (q : Candidate.Request) : Candidate.Request :=
  if let some hint := q.hint then {q with spec := hint.spec} else q

def Session.fetchAt (s : Session) (snapshot : Journal) (q : Candidate.Request) (initialMiss := false) :
    IO (Except Graph.Error Json) := do
  let cfg := s.client.cfg
  if let some d := Registry.SourcePolicy.check cfg q.spec q.root then
    return ← s.failure ⟨d.code, d.summary⟩ (RegistryError.describe cfg d.code d.summary d.detail)
  let q := pinned q
  match action cfg q snapshot with
  | .refuse d => s.failure ⟨d.code, d.summary⟩ (RegistryError.describe cfg d.code d.summary d.detail)
  | .reuse doc => return .ok doc
  | .load =>
    if q.full && !q.link then
      if let some emit := s.client.report then
        emit (.detail ("fetch manifest " ++ Config.redact q.spec.request.raw))
    let answer ← s.read q snapshot initialMiss
    if let .ok pkg := answer then
      if q.full && !q.link then
        s.journal.modify fun j => {j with manifests := j.manifests.insert (key q) pkg}
    return answer

def Session.fetch (s : Session) : Candidate.Fetch IO := fun q => do
  s.fetchAt (← s.journal.get) q

/-- Cached results and policy errors do not wait for a transport turn.
    This selects the schedule only. Every request still goes through
    fetchAt, including both source checks and any hint validation. -/
def waiting (cfg : Layers) (q : Candidate.Request) (j : Journal) : Bool :=
  if (Registry.SourcePolicy.check cfg q.spec q.root).isSome then false else
  let q := pinned q
  match action cfg q j with
  | .refuse _ | .reuse _ => false
  | .load =>
    match q.spec.registryTarget? with
    | some (target, _) => !(q.full && j.documents.contains (documentKey cfg target true))
    | none => true

/-- The host starts up to capacity requests together, admitting another
    after one finishes. A serial provider serves pending reads in start
    order, with each read bound to the cache it saw on admission. -/
def enqueue {α : Type} (parallelism : Nat) (pending : List α) (job : α) : Option α × List α :=
  let queue := pending ++ [job]
  if queue.length < Api.ArbIdealTasks.capacity parallelism then (none, queue)
  else (queue.head?, queue.tail)

def pendingURL (cfg : Layers) (j : Journal) (q : Candidate.Request) : Option String := do
  guard (waiting cfg q j)
  let q := pinned q
  guard (!q.hint.any (fun h => h.integrity.any fun sri => (Integrity.parse sri).isEmpty))
  let (target, _) ← q.spec.registryTarget?
  return (packumentRequest cfg target q.full).url

structure Pending where
  journal : Journal
  request : Candidate.Request
  url : Option String
  initialMiss : Bool

def Session.prefetch (s : Session) (requests : List Candidate.Request) : IO Unit := do
  let cores := s.client.parallelism
  let cfg := s.client.cfg
  if requests.length ≤ Api.ArbIdealTasks.capacity cores then
    let snapshot ← s.journal.get
    let urls := requests.map (pendingURL cfg snapshot)
    let missing ← s.client.snapshotMisses (urls.filterMap id)
    for q in requests, url in urls do
      let _ ← s.fetchAt snapshot q (url.any missing.contains)
    return
  let mut pending : List Pending := []
  for q in requests do
    let snapshot ← s.journal.get
    if !waiting cfg q snapshot then
      let _ ← s.fetchAt snapshot q
      continue
    -- A rolling queue may already have completed a transfer of this URL.
    -- Consult the disk on admission, not when the transfer is consumed.
    let url := pendingURL cfg snapshot q
    let missing ← match url with
      | some u => if pending.any (·.url == some u) then s.client.bucketMissing u else pure false
      | none => pure false
    let (ready, rest) := enqueue cores pending ⟨snapshot, q, url, missing⟩
    pending := rest
    if let some job := ready then
      let _ ← s.fetchAt job.journal job.request job.initialMiss
  for job in pending do
    let _ ← s.fetchAt job.journal job.request job.initialMiss

end Vnpm.Runtime.Manifests
