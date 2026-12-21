import Vnpm.Runtime.Extract
import Vnpm.Runtime.SaveInstall
import Vnpm.Runtime.Diff
import Vnpm.Runtime.Prepare
import Vnpm.Runtime.InstallDownload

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

def directory (s : Reify.Scheduled) (path label : String) (claim : Option String) : Run Tarball := do
  let cfg := s.ctx.cfg
  let client := s.ctx.session.client
  let doc ← match ← readDocument cfg path with
    | .ok doc => pure doc
    | .error r => fatal r
  let pkg ← normalizedPackage path doc.content
  let ctx := ⟨s.tree.opts.root,s.tree.opts.home⟩
  let access := Lifecycle.Prepare.policy cfg ctx s.ctx.access.grants.entries
  let (doc,pkg) ← match ← Prepare.run s.ctx.loaded s.ctx.scripts access path doc pkg label claim with
    | .error r => throw {code := "EPREPARE",result := r}
    | .ok pair => pure pair
  client.prepareArchive
  if let .error e ← Extension.check path {} then fatal (commandError cfg e.code e.message)
  let opts : Packlist.Options := {globalIgnore := ← DiffSource.globalIgnore cfg}
  let data ← match ← Pack.directory path doc pkg opts s.tree.opts.home with
    | .error err => fatal (commandError cfg "" err)
    | .ok data => pure data
  let notice := String.join (data.warnings.map fun (key, value) => warnTar cfg key value)
  let bytes ← match ← Pack.tarball s.ctx.loaded.ctx.nodeExe data.entries with
    | .error e => fatal (commandError cfg "TAR_BAD_ARCHIVE" e)
    | .ok bytes => pure bytes
  let hash ← measure (Download.algorithm claim) bytes
  let payload ← match Vnpm.Archive.capture claim bytes hash with
    | .ok payload => pure payload
    | .error e =>
      let err := Download.failure claim hash bytes.size e
      fatal (commandError cfg err.code err.message)
  let origin := "file:" ++ path
  let _ ← DiskCache.put client.cachePath ("pacote:tarball:" ++ origin) bytes
  return ⟨payload,path,origin,notice⟩

def fetch (s : Reify.Scheduled) (n : Node) (spec : Spec.Result) (direct : Bool)
    (claim : Option String) : Run Tarball := do
  let client := s.ctx.session.client
  let cfg := client.cfg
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
    if !linked && !pinnedGit && !cfg.flag "prefer-online" && !n.resolved.isEmpty then
      let started ← client.started
      let cached ← DiskCache.read client.cachePath digest
      if let some emit := client.report then
        -- pacote logs the creation of its cache stream as a hit. The
        -- stream can still fail, in which case a fallback follows.
        let label := Config.redact (match spec.source with
          | .path f => n.name ++ "@file:" ++ f.fetch
          | _ => spec.format)
        let ms := (← IO.monoMsNow) - started
        emit (.http ("cache " ++ label ++ " " ++ toString ms ++ "ms (cache hit)"))
        if let .error _ := cached then
          emit (.detail ("tarball no local data for " ++ label ++ ". Extracting by manifest."))
      if let .ok bytes := cached then
        return ⟨.checked bytes,spec.fetch?.getD "",spec.format,""⟩
  match spec.source with
  | .path file =>
    if file.archive then ExceptT.mk (client.fileTarball file claim (some spec.format) true)
    else directory s file.fetch spec.format claim
  | .git _ =>
    if claim.isSome && !pinnedGit then fatal (commandError cfg "ENOTSUP" "Git archive integrity is not supported")
    let access := Lifecycle.Prepare.policy cfg ⟨s.tree.opts.root,s.tree.opts.home⟩ s.ctx.access.grants.entries
    ExceptT.mk (client.gitTarball spec ⟨s.ctx.loaded,s.ctx.scripts,access⟩
      {globalIgnore := ← DiffSource.globalIgnore cfg} direct claim)
  | .remote url => InstallDownload.remote s n spec url claim
  | .registry (.version _) => InstallDownload.byVersion s spec claim
  | _ => fatal (commandError cfg "EINVALIDTREE" "Unrecognized package location")

structure Unpacked where
  staged : String
  pkg : Json
  notice : String

def stage (s : Reify.Scheduled) (tx : Transaction.Session) (n : Node)
    (processMask : Nat) : Run Unpacked := do
  let cfg := s.ctx.cfg
  let ctx : Spec.Context := ⟨s.tree.opts.root, s.tree.opts.home⟩
  let name := if n.resolved.isEmpty && !n.packageName.isEmpty then n.packageName else n.name
  let raw := if n.resolved.isEmpty then n.version else n.resolved
  let spec ← match Spec.resolve ctx name raw with
    | .error e => fatal (commandError cfg e.code e.message)
    | .ok spec => pure spec
  let claim ← required s n
  let tar ← fetch s n spec (rootEdge s.tree n) claim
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

end Vnpm.Runtime.Unpack
