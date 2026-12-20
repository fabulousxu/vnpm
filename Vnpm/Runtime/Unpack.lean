import Vnpm.Runtime.Extract
import Vnpm.Runtime.SaveInstall
import Vnpm.Runtime.Diff

namespace Vnpm.Runtime.Unpack

open Config Graph CLI Package HttpClient Registry Vnpm.Archive

abbrev Run := ExceptT CLI.Result IO

def required (s : Reify.Scheduled) (n : Node) : IO (Option String) := do
  if !n.integrity.isEmpty then return some n.integrity
  return (← s.ctx.session.journal.get).measured[n.resolved]?

def rootEdge (t : Tree) (n : Node) :=
  (t.edgesIn n.location).any fun e =>
    e.problem.isNone && (t.node? e.src).any (fun p => p.isRoot || p.workspace)

def checked (cfg : Layers) (claim : Option String) (payload : Payload) : Run Install.Extract.Source := do
  match Install.Extract.authorize claim payload with
  | .ok source => return source
  | .error e => throw (commandError cfg e.code e.message)

def directory (s : Reify.Scheduled) (path : String) (claim : Option String) : Run Tarball := do
  let cfg := s.ctx.cfg
  let client := s.ctx.session.client
  let doc ← ExceptT.mk (readDocument cfg path)
  let pkg ← normalizedPackage path doc.content
  if !cfg.flag "ignore-scripts" && !((pkg.get "scripts").text "prepare").isEmpty then
    throw (commandError cfg "ENOTSUP" "vnpm does not yet run directory prepare scripts")
  if let .error e ← Extension.check path {} then throw (commandError cfg e.code e.message)
  let opts : Packlist.Options := {globalIgnore := ← DiffSource.globalIgnore cfg}
  let data ← match ← Pack.directory path doc pkg opts s.tree.opts.home with
    | .error err => throw (commandError cfg "" err)
    | .ok data => pure data
  let notice := String.join (data.warnings.map fun (key, value) => warnTar cfg key value)
  let bytes ← match ← Pack.tarball s.ctx.loaded.ctx.nodeExe data.entries with
    | .error e => throw (commandError cfg "TAR_BAD_ARCHIVE" e)
    | .ok bytes => pure bytes
  let hash ← measure (Download.algorithm claim) bytes
  let payload ← match Vnpm.Archive.capture claim bytes hash with
    | .ok payload => pure payload
    | .error e =>
      let err := Download.failure claim hash bytes.size e
      throw (commandError cfg err.code err.message)
  let origin := "file:" ++ path
  let _ ← DiskCache.put client.cachePath ("pacote:tarball:" ++ origin) bytes
  return ⟨payload,path,origin,notice⟩

def accept (input : Except HttpClient.PackageError Tarball) : Run Tarball :=
  match input with
  | .error e => throw e.result
  | .ok t => pure t

def fetchLocal (s : Reify.Scheduled) (spec : Spec.Result) (direct : Bool)
    (claim : Option String) : Run Tarball := do
  let client := s.ctx.session.client
  let cfg := client.cfg
  if let some denial := SourcePolicy.check cfg spec direct then
    throw (RegistryError.describe cfg denial.code denial.summary denial.detail)
  if let some digest := claim then
    if (Integrity.parse digest).isEmpty then
      throw (commandError cfg Integrity.invalid.code Integrity.invalid.message)
    if !cfg.flag "prefer-online" then
      if let .ok bytes ← DiskCache.read client.cachePath digest then
        return ⟨.checked bytes,spec.fetch?.getD "",spec.format,""⟩
  match spec.source with
  | .path file =>
    if file.archive then accept (← client.fileTarball file claim (some spec.format) true)
    else
      client.prepareArchive
      directory s file.fetch claim
  | .git _ =>
    if claim.isSome then throw (commandError cfg "ENOTSUP" "Git archive integrity is not supported")
    accept (← client.gitTarball spec s.ctx.loaded.ctx.nodeExe {globalIgnore := ← DiffSource.globalIgnore cfg} direct)
  | _ => throw (commandError cfg "ENOTSUP" "vnpm does not yet extract remote tarballs")

structure Unpacked where
  staged : String
  pkg : Json
  notice : String

def stage (s : Reify.Scheduled) (tx : Transaction.Session) (n : Node)
    (processMask : Nat) : Run Unpacked := do
  let cfg := s.ctx.cfg
  let ctx : Spec.Context := ⟨s.tree.opts.root, s.tree.opts.home⟩
  let spec ← match Spec.resolve ctx n.name n.resolved with
    | .error e => throw (commandError cfg e.code e.message)
    | .ok spec => pure spec
  let claim ← required s n
  let tar ← fetchLocal s spec (rootEdge s.tree n) claim
  let source ← checked cfg claim tar.payload
  let mask := (cfg.string "umask").toNat?.getD 0
  let data ← match ← Extract.decode source mask processMask (spec.type == "file") with
    | .ok data => pure data
    | .error err => throw (commandError cfg "TAR_BAD_ARCHIVE" ("TAR_BAD_ARCHIVE: " ++ err))
  let staged ← tx.fresh
  Extract.write (tx.root / staged) data.files
  return ⟨staged,data.pkg,tar.notice⟩

end Vnpm.Runtime.Unpack
