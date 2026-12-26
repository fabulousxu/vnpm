import Vnpm.Runtime.Extract
import Vnpm.Runtime.CacheRepair
import Vnpm.Runtime.SaveInstall
import Vnpm.Runtime.Diff
import Vnpm.Runtime.Prepare
import Vnpm.Runtime.InstallDownload
import Vnpm.Runtime.Retirement

namespace Vnpm.Runtime.Unpack

open Config Graph CLI Package HttpClient Registry Vnpm.Archive

abbrev Run := ExceptT HttpClient.PackageError IO

def fatal (r : CLI.Result) : Run α := throw {result := r}

def required (s : Reify.Scheduled) (n : Node) : IO (Option String) := do
  if !n.integrity.isEmpty then return some n.integrity
  return (← s.ctx.session.journal.get).measured[n.resolved]?

def rootEdge (t : Tree) (n : Node) :=
  (t.edgesIn n.location).any fun e =>
    e.problem.isNone && (t.node? e.src).any (fun p => p.isRoot || p.workspace)

def checked (cfg : Layers) (claim : Option String) (payload : Payload) : Run Install.Extract.Source := do
  match Install.Extract.authorize claim payload with
  | .ok source => return source
  | .error e => fatal (commandError cfg e.code e.message)

/-- Arborist moves changed and removed top-level diff entries aside before
    extraction. Our transaction stages first, so exclude those directories
    and their descendants from local directory reads. -/
def retiredSource (plan : Install.Diff.Plan) (path : String) : Bool :=
  plan.changes.any fun change =>
    (Retirement.shallow change).any (fun n => Install.RegistrySource.prefixPath path n.path)

/-- Like file archives, pacote retries missing directory sources once. -/
def directoryDocument (cfg : Layers) (path label : String) (claim : Option String)
    (retired : Bool) : Run (Package.Document × String) := do
  let manifest := Path.absolute path "package.json"
  let read := if retired then pure (.error (CLI.PackageError.missing cfg manifest))
    else readDocument cfg path
  match ← read with
  | .ok doc => return (doc,"")
  | .error e =>
    -- readDocument reports ENOENT as the shell status of errno -2.
    if e.exitCode != 254 then fatal e
    let warning := retryWarning cfg label claim
    match ← read with
    | .ok doc => return (doc,warning)
    | .error e =>
      if e.exitCode != 254 then throw (tarError e warning)
      throw (tarError e (warning ++ warning) "ENOENT"
        ("ENOENT: no such file or directory, open '" ++ manifest ++ "'"))

def directory (s : Reify.Scheduled) (file : Spec.Local) (label : String)
    (claim : Option String) : Run Tarball := do
  let path := file.fetch
  let retired := retiredSource s.plan path
  let cfg := s.ctx.cfg
  let client := s.ctx.session.client
  let (doc,retry) ← directoryDocument cfg path label claim retired
  let pkg ← normalizedPackage path doc.content
  let ctx := ⟨s.tree.opts.root,s.tree.opts.home⟩
  let access := Lifecycle.Prepare.policy cfg ctx s.ctx.access.grants.entries
  let (doc,pkg) ← match ← Prepare.run s.ctx.loaded s.ctx.scripts access path doc pkg label claim with
    | .error r => throw {code := "EPREPARE",result := r}
    | .ok pair => pure pair
  client.prepareArchive
  s.ctx.observer.start "arborist:ctor"
  if let .error e ← Extension.check path {} then fatal (commandError cfg e.code e.message)
  let opts : Packlist.Options := {globalIgnore := ← DiffSource.globalIgnore cfg}
  s.ctx.observer.stop "arborist:ctor"
  let data ← match ← Pack.directory path doc pkg opts s.tree.opts.home with
    | .error err => fatal (commandError cfg "" err)
    | .ok data => pure data
  let notice := retry ++ String.join (data.warnings.map fun (key, value) => warnTar cfg key value)
  let bytes ← match ← Pack.tarball s.ctx.loaded.ctx.nodeExe data.entries with
    | .error e => fatal (commandError cfg "TAR_BAD_ARCHIVE" e)
    | .ok bytes => pure bytes
  let hash ← measure (Download.algorithm claim) bytes
  let payload ← match Vnpm.Archive.capture claim bytes hash with
    | .ok payload => pure payload
    | .error e =>
      let err := Download.failure claim hash bytes.size e
      fatal (commandError cfg err.code err.message)
  let origin := file.save
  let _ ← DiskCache.put client.cachePath ("pacote:tarball:" ++ origin) bytes
  return ⟨payload,path,origin,notice⟩

/-- A cache stream is scheduled from a source-policy checked spec. Keep
    the digest needed by the final authorization even after a cache miss. -/
structure Request where
  node : Node
  spec : Spec.Result
  direct : Bool
  pinnedGit : Bool
  claim : Option String
  lookup : Bool

def Request.label (r : Request) : String :=
  Config.redact (match r.spec.source with
    | .path f => r.node.name ++ "@file:" ++ f.fetch
    | _ => r.spec.format)

def eligible (linked pinned prefer : Bool) (resolved : String) (claim : Option String) : Bool :=
  !linked && !pinned && !prefer && !resolved.isEmpty && claim.isSome

def openRequest (s : Reify.Scheduled) (n : Node) : Run Request := do
  let client := s.ctx.session.client
  let started ← client.started
  let cfg := s.ctx.cfg
  let ctx : Spec.Context := ⟨s.tree.opts.root, s.tree.opts.home⟩
  let name := if n.resolved.isEmpty && !n.packageName.isEmpty then n.packageName else n.name
  let raw := if n.resolved.isEmpty then n.version else n.resolved
  let spec ← match Spec.resolve ctx name raw with
    | .error e => fatal (commandError cfg e.code e.message)
    | .ok spec => pure spec
  let claim ← required s n
  let direct := rootEdge s.tree n
  let spec ← InstallDownload.check s n spec direct
  -- A resolved public Git commit can also be a generic HTTPS spec
  -- after the hosted provider's canonical git+https URL is reparsed.
  let pinnedGit := match spec.source with
    | .git g => g.attrs.commit.any Package.GitSource.validId &&
        ((Package.GitRemote.route false (GitHosted.transport g)).toOption.any fun
          | .fetch _ => true
          | _ => false)
    | _ => false
  if let some digest := claim then
    if (Integrity.parse digest).isEmpty then
      fatal (commandError cfg Integrity.invalid.code Integrity.invalid.message)
  let linked := !cfg.isGlobal && cfg.string "install-strategy" == "linked"
  let r : Request := ⟨n,spec,direct,pinnedGit,claim,
    eligible linked pinnedGit (cfg.flag "prefer-online") n.resolved claim⟩
  if r.lookup then
    if let some emit := client.report then
      -- As in pacote, this reports stream creation. A missing or invalid
      -- entry is still handled by the normal fallback.
      let ms := (← IO.monoMsNow) - started
      emit (.http ("cache " ++ r.label ++ " " ++ toString ms ++ "ms (cache hit)"))
  return r

def candidates (expected : List Integrity.Hash) : List (List String) :=
  let best := Integrity.strongest expected
  expected.filterMap fun h =>
    if some h.alg == best then Vnpm.Cache.content h else none

def Request.missed (r : Request) : Request := {r with lookup := false}

def miss (client : Client) (r : Request) : IO Unit := do
  if let some emit := client.report then
    emit (.detail ("tarball no local data for " ++ r.label ++ ". Extracting by manifest."))

def probePaths (lookup : Bool) (claim : Option String) : List (List String) :=
  if lookup then claim.toList.flatMap (fun sri => candidates (Integrity.parse sri)) else []

def Request.afterProbe (r : Request) (present : Bool) : Request :=
  if present then r else r.missed

/-- Both entry points start the cache streams before any fallback writes.
    Look for candidate files without keeping the whole batch in memory.
    A positive lookup never authorizes extraction. DiskCache.read repeats
    the path checks and verifies the bytes when consuming the stream. -/
def probe (client : Client) (r : Request) : IO Request := do
  let present ← (probePaths r.lookup r.claim).anyM fun parts => do
    return (← DiskCache.pathFor client.cachePath parts).isSome
  if r.lookup && !present then miss client r
  return r.afterProbe present

inductive Job where
  | single (n : Node)
  | failed (n : Node) (err : HttpClient.PackageError)
  | queued (r : Request)

def Job.node : Job → Node
  | .single n | .failed n _ => n
  | .queued r => r.node

def Job.coldRemote : Job → Bool
  | .queued r => !r.lookup && (r.spec.source matches .remote _)
  | _ => false

def Job.pendingURL : Job → Option String
  | .queued r =>
    if r.lookup then none else
    match r.spec.source with
    | .remote url => some url
    | _ => none
  | _ => none

def Job.initialMiss (j : Job) (missing : Std.HashSet String) : Bool :=
  j.pendingURL.any missing.contains

/-- Pacote starts a separate HTTP cache lookup for each pending tarball. -/
def initialMisses (client : Client) (jobs : List Job) : IO (Std.HashSet String) :=
  client.snapshotMisses (jobs.filterMap Job.pendingURL)

def Job.servedBy (base : Address.URL) : Job → Bool
  | .queued r =>
    match r.spec.source with
    | .remote url => (Address.parse url).any (Install.RegistrySource.covers base)
    | _ => false
  | _ => false

structure Batch where
  jobs : List Job
  settle : Bool

/-- Only received HTTP errors can be held until the batch settles.
    Local, integrity and transport failures still stop the operation. -/
def Batch.deferHttp (b : Batch) (e : HttpClient.PackageError) : Bool :=
  b.settle && e.status.any (fun status => 400 ≤ status && status < 600)

/-- Pacote can start a remote request immediately when there is no digest
    to probe. A fallback waits for a cache miss. Keep the probe order and
    the order of each group. Do not move work around failures, cache hits
    or local sources (which can themselves run preparation hooks). -/
def dispatch (jobs : List (Job × Bool)) : Batch :=
  if jobs.all (fun p => p.1.coldRemote) ∧ jobs.any Prod.snd ∧ jobs.any (fun p => !p.2) then
    let (early, later) := jobs.partition (fun p => !p.2)
    ⟨(early ++ later).map Prod.fst, true⟩
  else ⟨jobs.map Prod.fst, false⟩

/-- promise-all-reject-late chooses the first error in the original visit
    order, even when that transfer started after a cache probe. -/
def firstFailure (nodes : List Node) (failures : Graph.Map HttpClient.PackageError) :=
  nodes.findSome? (fun n => failures[n.location]?)

def batch (s : Reify.Scheduled) (nodes : List Node) : IO Batch := do
  let client := s.ctx.session.client
  let queue ← nodes.mapM fun n => do
    if n.isLink then return Job.single n
    match ← (openRequest s n).run with
    | .error e => return Job.failed n e
    | .ok r => return Job.queued r
  let prepared ← queue.mapM fun job => do
    let .queued r := job | return (job, false)
    return (Job.queued (← probe client r), r.lookup)
  -- Package and advisory fetches share the installation cache. Join
  -- after probing, before consuming or replacing any of those blobs.
  if prepared.any (fun p => !p.1.node.isLink) then discard s.ctx.observer.audit.join
  -- Do not delay rejection across registries, optional branches or patches.
  let plain := (Address.parse (s.ctx.cfg.string "registry")).any fun base =>
    prepared.all fun (job, _) =>
      let loc := job.node.location
      job.servedBy base && !(s.tree.flagsAt loc).optional && !s.solution.patches.byLocation.contains loc
  if !plain then return ⟨prepared.map Prod.fst, false⟩
  return dispatch prepared

def fetch (s : Reify.Scheduled) (r : Request) (initialMiss := false) : Run Tarball := do
  let client := s.ctx.session.client
  let cfg := client.cfg
  let ⟨n,spec,direct,pinnedGit,claim,lookup⟩ := r
  if lookup then
    if let some digest := claim then
      match ← DiskCache.read client.cachePath digest with
      | .ok bytes => return ⟨.checked bytes,spec.fetch?.getD "",spec.format,""⟩
      | .error e =>
        if e.code == "EINTEGRITY" then
          if let .arborist _ := client.profile then
            if let some emit := client.report then
              let warning := "tarball cached data for " ++ r.label ++ " (" ++ digest ++
                ") seems to be corrupted. Refreshing cache."
              emit (.warning (Config.redact warning))
            CacheRepair.discard client.cachePath digest
        else miss client r
  match spec.source with
  | .path file =>
    if file.archive then ExceptT.mk (client.fileTarball file claim (some spec.format) true)
    else directory s file spec.format claim
  | .git _ =>
    if claim.isSome && !pinnedGit then fatal (commandError cfg "ENOTSUP" "Git archive integrity is not supported")
    let access := Lifecycle.Prepare.policy cfg ⟨s.tree.opts.root,s.tree.opts.home⟩ s.ctx.access.grants.entries
    ExceptT.mk (client.gitTarball spec ⟨s.ctx.loaded,s.ctx.scripts,access⟩
      {globalIgnore := ← DiffSource.globalIgnore cfg} direct claim)
  | .remote url => InstallDownload.remote s n spec url claim initialMiss
  | .registry (.version _) => InstallDownload.byVersion s spec claim
  | _ => fatal (commandError cfg "EINVALIDTREE" "Unrecognized package location")

structure Unpacked where
  staged : String
  pkg : Json
  notice : String

def consume (s : Reify.Scheduled) (tx : Transaction.Session) (processMask : Nat)
    (r : Request) (initialMiss := false) : Run Unpacked := do
  let cfg := s.ctx.cfg
  let spec := r.spec
  let claim := r.claim
  let tar ← fetch s r initialMiss
  let source ← checked cfg claim tar.payload
  let mask := (cfg.string "umask").toNat?.getD 0
  let data ← match ← Extract.decode source mask processMask (spec.type == "file") with
    | .ok data => pure data
    | .error err =>
      let msg := "TAR_BAD_ARCHIVE: " ++ err
      throw (tarError (commandError cfg "TAR_BAD_ARCHIVE" msg) tar.notice "TAR_BAD_ARCHIVE" msg)
  let staged ← tx.fresh
  Extract.write (tx.root / staged) data.files
  return ⟨staged,data.pkg,tar.notice⟩

def stageJob (s : Reify.Scheduled) (tx : Transaction.Session) (job : Job)
    (processMask : Nat) (missing : Std.HashSet String := {}) : Run Unpacked := do
  let r ← match job with
    | .single n => openRequest s n
    | .failed _ e => throw e
    | .queued r => pure r
  consume s tx processMask r (job.initialMiss missing)

def stage (s : Reify.Scheduled) (tx : Transaction.Session) (n : Node)
    (processMask : Nat) : Run Unpacked :=
  stageJob s tx (.single n) processMask

end Vnpm.Runtime.Unpack
