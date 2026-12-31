import Vnpm.Archive.GitModules
import Vnpm.Archive.GitAttributes
import Vnpm.Archive.GitBins
import Vnpm.Runtime.Pack
import Vnpm.Runtime.Tarball
import Vnpm.Runtime.Git
import Vnpm.Runtime.GitRemote
import Vnpm.Runtime.GitPrepare
import Vnpm.Runtime.GitArchive

namespace Vnpm.Runtime.GitSource

open Package.GitSource Vnpm.Archive.GitTree CLI Config HttpClient

abbrev Run := ExceptT Result IO

/-- A library caller can supply the picker settings from its own options
    and receive the original failure fields before CLI formatting. -/
structure Observer where
  transport : GitRemote.Observation := {}
  /-- The package library fetched and selected the commit in its first
      process. The follow-up can clone the exact commit without a second
      advertisement. Always verify the actual commit in the new mirror. -/
  follow : Option Package.GitRemote.Clone := none
  objectsOnly : Bool := false
  narrow : Bool := false
  shallow : Bool := false
  advertise : List Ref → IO Unit := fun _ => pure ()
  options : Option Registry.Pick.Options := none
  selection : Json → Registry.Pick.Options → String → Registry.Pick.Error → IO Unit :=
    fun _ _ _ _ => pure ()
  missing : String → IO Unit := fun _ => pure ()

/-- Use the local object store only. No network transport, worktree checkout,
    filter, submodule update, replace objects, or inherited Git environment. -/
private def runGit (cfg : Layers) (dir : String) (args : Array String)
    (input : Option ByteArray := none) (refName : Option String := none) (o : Observer := {}) :
    Run ByteArray := do
  let args := #["--no-optional-locks", "--no-replace-objects", "--no-pager",
    "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "protocol.allow=never"] ++ args
  let output ← IO.Process.binOutput {
    cmd := "/usr/bin/git", args, cwd := some dir, inheritEnv := false
    env := #[("GIT_CONFIG_NOSYSTEM", some "1"), ("GIT_CONFIG_GLOBAL", some "/dev/null"),
      ("GIT_ATTR_NOSYSTEM", some "1"),
      ("GIT_NO_LAZY_FETCH", some "1"), ("GIT_ALLOW_PROTOCOL", some ""),
      ("GIT_TERMINAL_PROMPT", some "0"), ("LC_ALL", some "C")]} input
  if output.exitCode != 0 then
    if let some ref := refName then
      if output.exitCode == 1 then
        -- Match the public checkout diagnostic. Resolution itself is read-only.
        o.missing ref
        let reason := "error: pathspec '" ++ ref ++ "' did not match any file(s) known to git"
        throw (Git.failure cfg "git" ["--no-replace-objects", "checkout", ref] ⟨1, "", reason⟩)
    let err := String.fromUTF8? output.stderr
    throw (commandError cfg "EGIT" (redact (err.getD "Cannot read Git objects").trimAscii.toString))
  return output.stdout

private def text (cfg : Layers) (bytes : ByteArray) : Run String := do
  let some s := String.fromUTF8? bytes | throw (commandError cfg "EGIT" "Expected UTF-8 Git metadata")
  return s

private def selectRef (o : Observer) (cl : Client) (g : Package.Spec.Git) (name : Option String) (refs : List Ref) :
    Run String := do
  let cfg := cl.cfg
  o.advertise refs
  let opts := o.options.getD (Registry.ReleasePolicy.direct cfg (← DiskCache.clock) cl.platform.node)
  let ref ← match requested g name refs opts with
    | .ok ref => pure ref
    | .error err =>
      o.selection (catalog refs name) opts (g.attrs.range.getD "") err
      throw (selectionFailure cfg err)
  if !safeRef ref then throw (commandError cfg "EGIT" "Invalid Git revision")
  return ref

def commit (cfg : Layers) (dir ref : String) (o : Observer := {}) : Run Package.GitSource.Id := do
  if !safeRef ref then throw (commandError cfg "EGIT" "Invalid Git revision")
  let raw ← runGit cfg dir #["rev-parse", "--verify", "-q", "--end-of-options", ref ++ "^{commit}"] none (some ref) o
  let some sha := id? (← text cfg raw).trimAscii.toString |
    throw (commandError cfg "EGIT" "Expected a Git commit ID")
  unless Package.GitSource.verify ref sha do
    throw (commandError cfg "EGITCHECKOUT" s!"Commit mismatch: expected SHA {ref} and cloned HEAD {sha.text}")
  return sha

/-- A literal ID can itself be an advertised short name. Look for just
    these two refs. A detached store with no branches or tags is valid. -/
private def localCommit (cfg : Layers) (dir claim : String) (o : Observer) :
    Run Package.GitSource.Id := do
  let data ← text cfg (← runGit cfg dir #["for-each-ref", "--format=%(refname)", "--",
    "refs/heads/" ++ claim, "refs/tags/" ++ claim])
  let actual ← commit cfg dir (declaredRef claim (data.splitOn "\n")) o
  match confirmCommit claim actual with
  | .ok sha => return sha
  | .error msg => throw (commandError cfg "EGITCHECKOUT" msg)

open Package.GitModule Vnpm.Archive.GitModules

private def gitResult {α : Type} (cfg : Layers) (value : Except String α) : Run α :=
  match value with
  | .error msg => throw (commandError cfg "EGIT" msg)
  | .ok v => pure v

private def readBatch (cfg : Layers) (dir : String) (blobs : Array Blob) : Run Files := do
  if blobs.isEmpty then return {}
  let input := String.join (blobs.toList.map fun b => b.hash.text ++ "\n")
  let bytes ← runGit cfg dir #["cat-file", "--batch"] (some input.toUTF8)
  gitResult cfg (decode blobs bytes)

private def childPlan (cfg : Layers) (dir : String) (origin : Origin) (mount : String)
    (config : Blob) (links : Array Link) : Run (Array Child) := do
  let contents ← readBatch cfg dir #[config]
  let some raw := contents[".gitmodules"]? | throw (commandError cfg "EGIT" "Missing submodule config")
  if raw.data.contains 0 then throw (commandError cfg "EGIT" "Invalid submodule config")
  let data ← text cfg (← runGit cfg dir #["config","--no-includes","--null","--file","-","--list"] (some raw))
  let urls ← gitResult cfg (mapping data)
  links.mapM fun item => do
    let some child := plan origin mount urls item | throw (commandError cfg "EGIT" "Unsafe or missing submodule")
    return child

open Vnpm.Archive.GitAttributeRules

/-- Resolve patterns in a fresh repository with only the applicable rule
    blobs from this tree. No source worktree, index, info/attributes, user
    configuration or filter driver is consulted. Package bytes are unmodified. -/
private def checkout (cfg : Layers) (dir : String) (tree : Layout)
    (selected : Array (String × Blob)) (files : Files) (left : Balance) :
    Run (Files × Balance) := do
  if selected.isEmpty then return (files,left)
  let paths := selected.map Prod.fst
  let rules := applicable tree.regular paths
  if rules.isEmpty then return (files,left)
  let cached := existing selected files
  let missing := rules.filter (fun b => !cached.contains b.name)
  let some left := left.reserve (batchSize missing) 0 |
    throw (commandError cfg "EFBIG" "Git attribute files exceed size limit")
  let extra ← readBatch cfg dir missing
  let response ← ExceptT.mk <| IO.FS.withTempDir fun temp => do
    let work : Run ByteArray := do
      let _ ← runGit cfg temp.toString #["init","--template=","-q"]
      for b in rules do
        unless isRules b.name do throw (commandError cfg "EGIT" "Invalid Git attribute path")
        let some raw := cached[b.name]? <|> extra[b.name]? |
          throw (commandError cfg "EGIT" "Missing Git attribute file")
        let dest := temp / b.name
        if let some parent := dest.parent then IO.FS.createDirAll parent
        IO.FS.writeBinFile dest (query raw)
      let args := #["-c","core.attributesFile=/dev/null","check-attr","--stdin","-z"] ++
        Vnpm.Archive.GitAttributes.attributes
      runGit cfg temp.toString args (some (Vnpm.Archive.GitAttributes.request paths))
    work.run
  let fields ← gitResult cfg (Vnpm.Archive.GitAttributes.decodeFields paths (← text cfg response) true)
  gitResult cfg (Vnpm.Archive.GitAttributes.checkout (selected.map Prod.snd) fields files left)

private def walk (cl : Client) (transport : GitRemote.Observation) (subdir : String) (pack : Bool) (depth : Nat)
    (prior : Vnpm.Archive.GitModules.Bundle) (dir : String) (node : Child) :
    Run Vnpm.Archive.GitModules.Bundle := do
  let cfg := cl.cfg
  let data ← text cfg (← runGit cfg dir #["ls-tree", "-rlz", "--full-tree", node.commit.text, "--"])
  let tree ← gitResult cfg (layout data)
  let selected := tree.regular.filterMap fun b =>
    (select subdir node.mount pack b).map (b.name, ·)
  let entries := selected.map Prod.snd
  let paths := if pack then entries.map (·.name) else tree.regular.filterMap fun b =>
    relative subdir (Graph.Location.join node.mount b.name)
  let config := tree.regular.find? (·.name == ".gitmodules")
  let size := if tree.links.isEmpty then 0 else (config.map (·.size)).getD 0
  let some left := prior.balance.reserve (batchSize entries + size) tree.links.size |
    throw (commandError cfg "EFBIG" "Git object or submodule limit exceeded")
  let rawFiles ← readBatch cfg dir entries
  let (files,left) ← checkout cfg dir tree selected rawFiles left
  let mut next ← gitResult cfg (Vnpm.Archive.GitModules.append
    {prior with balance := left, paths := prior.paths ++ paths} entries files)
  if tree.links.isEmpty then return next
  let some config := config | throw (commandError cfg "EGIT" "Missing .gitmodules")
  if size > 1048576 then throw (commandError cfg "EFBIG" "Git submodule configuration is too large")
  match depth with
  | 0 => throw (commandError cfg "EFBIG" "Git submodule recursion limit exceeded")
  | fuel + 1 =>
    for child in ← childPlan cfg dir node.origin node.mount config tree.links do
      let state := next
      next ← GitRemote.withPinned cl child.origin (o := transport) fun repo => do
        let _ ← commit cfg repo child.commit.text
        walk cl transport subdir pack fuel state repo child
    return next

private def originOf (cfg : Layers) (g : Package.Spec.Git) (dir : String) : Run Origin := do
  match Package.GitRemote.repositoryRoute (cfg.flag "offline") g with
  | .ok (.localStore _) =>
    let real := (← IO.FS.realPath dir).toString
    return .disk (Config.Path.parent real) real
  | .ok (.fetch u) => return .remote u
  | .error _ => throw (commandError cfg "EGIT" "Invalid repository origin")

abbrev Snapshot := GitPrepare.Snapshot

private def readStore (o : Observer) (cl : Client) (pack : Bool) (g : Package.Spec.Git)
    (select : List Ref → Run String) (subdir dir : String) (selected : Option String) :
    Run Snapshot := do
  let cfg := cl.cfg
  let path := System.FilePath.mk dir
  unless (← (path / ".git").pathExists) || ((← (path / "objects").isDir) && (← (path / "HEAD").pathExists)) do
    throw (commandError cfg "EGIT" ("Not a local Git repository: " ++ dir))
  let sha ← match selected with
    | some ref => commit cfg dir ref o
    | none => do
      let mut refs := []
      if g.attrs.range.isSome || g.attrs.commit.any (fun ref => !validId ref) then
        let data ← text cfg (← runGit cfg dir #["show-ref", "--head", "--dereference"])
        refs := (data.splitOn "\n").filterMap readRef
      let wanted ← select refs
      if let some claim := declaredCommit g.attrs then
        localCommit cfg dir claim o
      else
        commit cfg dir (Package.GitRemote.pin refs wanted) o
  if cl.command == "cache" && g.attrs.range.isSome then cl.prepareArchive
  let root : Child := ⟨← originOf cfg g dir, "", sha⟩
  let contents ← walk cl o.transport subdir pack 12 {balance := ⟨Runtime.Archive.limit, 128⟩} dir root
  let blobs := contents.blobs
  let files := contents.files
  let source := Graph.Location.join (Graph.Location.join dir subdir) "package.json"
  let some raw := files["package.json"]? | throw (CLI.PackageError.missing cfg source)
  let doc ← match Package.decode source (Utf8.decode raw) with
    | .error e => throw (CLI.PackageError.malformed cfg e)
    | .ok doc => pure doc
  let bins ← gitResult cfg (Vnpm.Archive.GitBins.discover doc.content contents.paths)
  let pkg := manifest g sha (Package.Normalize.withBins doc.content bins)
  return ⟨doc, pkg, blobs.map Blob.item, files, "", sha, scopedAddress g sha (rawFolder g.attrs)⟩

/-- The manifest path never comes from a checkout. Only request its blob
    for metadata, and use a bounded batch of all regular blobs for packing. -/
def read (cl : Client) (spec : Package.Spec.Result) (root pack : Bool) (o : Observer := {}) : Run Snapshot := do
  let cfg := cl.cfg
  if let some d := Registry.SourcePolicy.check cfg spec root then
    throw (RegistryError.describe cfg d.code d.summary d.detail)
  let .git g := spec.source | throw (commandError cfg "EGIT" "Expected Git source")
  let g := Package.GitHosted.transport g
  let o := match cl.gitInspection g with
    | none => o
    | some checked => {o with transport := {o.transport with
        inspection := some checked, delays := some checked.delays, limit := checked.limit}}
  let some subdir := lookupFolder g cfg.ignorePackageScripts |
    throw (commandError cfg "EGIT" "Invalid Git subdirectory")
  let pin := if o.objectsOnly then none else Vnpm.Archive.GitArchive.fixed g spec.request.name
  let mut notice := ""
  if let some fixed := pin then
    cl.prepareArchive
    match ← GitArchive.load cl g fixed subdir with
    | .ready snapshot => return snapshot
    | .fallback text => notice := text
  -- cache add resolves the named spec before opening a temporary cache.
  let select := selectRef o cl g (if cl.command == "cache" then spec.request.name else none)
  let mode := Package.GitRemote.repositoryRoute (cfg.flag "offline") g
  if mode.isOk && (cl.command != "cache" || g.attrs.range.isNone) then cl.prepareArchive
  -- The manifest process already obtained the advertisement. A branch
  -- can move while the user is confirming the installation. Fetch and
  -- verify exactly the inspected commit, without selecting a second ref.
  if let some checked := o.transport.inspection then
    if let .ok (.fetch u) := mode then
      return ← GitRemote.withPinned cl (.remote u) (fun dir =>
        readStore o cl (pack || pin.isSome) g select subdir dir (some checked.commit.text))
        (if pack then checked.hint else checked.sourceHint) checked.shallow o.transport
  if !root && pack && g.attrs.range.isNone then
    if let some hint := o.follow then
      if let some id := g.attrs.commit.bind id? then
        if let .ok (.fetch u) := mode then
          return ← GitRemote.withPinned cl (.remote u) (fun dir =>
            readStore o cl pack g select subdir dir (some id.text)) hint o.shallow o.transport
  let snapshot ← GitRemote.withStore cl g select (readStore o cl (pack || pin.isSome) g select subdir) o.narrow o.shallow o.transport
  return {snapshot with notice}

def notice (cfg : Layers) (spec : Package.Spec.Result) : String :=
  match spec.source with
  | .git g => String.join (g.attrs.warnings.map (warnTar cfg "npm-package-arg"))
  | _ => ""

end Vnpm.Runtime.GitSource

namespace Vnpm.Runtime.HttpClient

open CLI Config Vnpm.Archive

def Client.gitManifest (cl : Client) (spec : Package.Spec.Result) (root := false) (asDocument := false)
    (bindDirectory := false) (observer : GitSource.Observer := {}) : IO (Except PackageError Packument) := do
  let notice := GitSource.notice cl.cfg spec
  match ← (GitSource.read cl spec root false observer).run with
  | .error e => return .error (tarError e notice)
  | .ok s =>
    let notice := notice ++ s.notice
    let s := {s with pkg := s.manifest bindDirectory}
    if let .git g := spec.source then
      if (Vnpm.Archive.GitArchive.fixed g spec.request.name).isSome then
        if ["view", "completion", "cache", "fund"].contains cl.command then
          return .error (tarError (commandError cl.cfg ""
            "GitFetcher requires an Arborist constructor to pack a tarball") notice)
        let files ← match Vnpm.Archive.GitTree.prepare s.doc s.pkg s.blobs s.files with
          | .ok (entries, _) => pure entries
          | .error err => return .error (tarError (commandError cl.cfg "EGIT" err) notice)
        let bytes ← match ← Pack.tarball cl.nodeExe files with
          | .ok data => pure data
          | .error err => return .error (tarError (commandError cl.cfg "TAR_BAD_ARCHIVE" err) notice)
        let origin := s.pkg.text "_from"
        let _ ← DiskCache.put cl.cachePath ("pacote:tarball:" ++ origin) bytes
        let hash ← measure .sha512 bytes
        return ← cl.readArchive ⟨.measured bytes hash, s.pkg.text "_resolved", origin, notice⟩ asDocument
    let data := if asDocument then Package.GitSource.document (cl.cfg.string "tag") s.pkg else s.pkg
    return .ok ⟨data, notice⟩

def Client.gitTarball (cl : Client) (spec : Package.Spec.Result) (scripts : GitPrepare.Context)
    (opts : Packlist.Options := {}) (root := false) (repacked : Option String := none) :
    IO (Except PackageError Tarball) := do
  let cfg := cl.cfg
  let mut notice := GitSource.notice cfg spec
  if repacked.isSome then
    -- The provider's representation is not the npm package. Do not
    -- advertise an npm integrity claim to Git or the provider.
    let msg := "skipping integrity check for git dependency " ++ spec.fetch?.getD "null"
    notice := notice ++ logLines cfg "warn" (paint cfg.logColor "94" "39" msg)
  let s ← match ← (GitSource.read cl spec root true).run with
    | .error e => return .error (tarError e notice)
    | .ok snapshot => pure snapshot
  notice := notice ++ s.notice
  let files ← match ← GitPrepare.run scripts cl s opts with
    | .error e => return .error (tarError e notice)
    | .ok result => pure result
  for (key, msg) in files.warnings do notice := notice ++ warnTar cfg key msg
  let bytes ← match ← Pack.tarball scripts.loaded.ctx.nodeExe files.entries with
    | .error msg => return .error (tarError (commandError cfg "TAR_BAD_ARCHIVE" msg) notice)
    | .ok data => pure data
  -- Enforce the actual lock/manifest claim on the repacked bytes,
  -- before adding them to the package cache or extracting them.
  let hash ← measure (Registry.Download.algorithm repacked) bytes
  let payload ← match capture repacked bytes hash with
    | .ok payload => pure payload
    | .error cause =>
      let err := Registry.Download.failure repacked hash bytes.size cause
      return .error (tarError (commandError cfg err.code err.message) notice err.code err.message)
  let origin := s.pkg.text "_from"
  let _ ← DiskCache.put cl.cachePath ("pacote:tarball:" ++ origin) bytes
  return .ok ⟨payload, s.pkg.text "_resolved", origin, notice⟩

end Vnpm.Runtime.HttpClient
