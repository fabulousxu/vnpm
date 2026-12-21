import Vnpm.Archive.GitModules
import Vnpm.Runtime.Pack
import Vnpm.Runtime.Tarball
import Vnpm.Runtime.Git
import Vnpm.Runtime.GitRemote

namespace Vnpm.Runtime.GitSource

open Package.GitSource Vnpm.Archive.GitTree CLI Config HttpClient

abbrev Run := ExceptT Result IO

/-- Use the local object store only. No network transport, worktree checkout,
    filter, submodule update, replace objects, or inherited Git environment. -/
private def runGit (cfg : Layers) (dir : String) (args : Array String)
    (input : Option ByteArray := none) (refName : Option String := none) : Run ByteArray := do
  let args := #["--no-optional-locks", "--no-replace-objects", "--no-pager",
    "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "protocol.allow=never"] ++ args
  let output ← IO.Process.binOutput {
    cmd := "/usr/bin/git", args, cwd := some dir, inheritEnv := false
    env := #[("GIT_CONFIG_NOSYSTEM", some "1"), ("GIT_CONFIG_GLOBAL", some "/dev/null"),
      ("GIT_NO_LAZY_FETCH", some "1"), ("GIT_ALLOW_PROTOCOL", some ""),
      ("GIT_TERMINAL_PROMPT", some "0"), ("LC_ALL", some "C")]} input
  if output.exitCode != 0 then
    if let some ref := refName then
      if output.exitCode == 1 then
        -- Match the public checkout diagnostic. Resolution itself is read-only.
        let reason := "error: pathspec '" ++ ref ++ "' did not match any file(s) known to git"
        throw (Git.failure cfg "git" ["--no-replace-objects", "checkout", ref] ⟨1, "", reason⟩)
    let err := String.fromUTF8? output.stderr
    throw (commandError cfg "EGIT" (redact (err.getD "Cannot read Git objects").trimAscii.toString))
  return output.stdout

private def text (cfg : Layers) (bytes : ByteArray) : Run String := do
  let some s := String.fromUTF8? bytes | throw (commandError cfg "EGIT" "Expected UTF-8 Git metadata")
  return s

private def selectRef (cl : Client) (g : Package.Spec.Git) (name : Option String) (refs : List Ref) :
    Run String := do
  let cfg := cl.cfg
  let opts := Registry.ReleasePolicy.direct cfg (← DiskCache.clock) cl.platform.node
  let ref ← match requested g name refs opts with
    | .ok ref => pure ref
    | .error err => throw (selectionFailure cfg err)
  if !safeRef ref then throw (commandError cfg "EGIT" "Invalid Git revision")
  return ref

def commit (cfg : Layers) (dir ref : String) : Run Package.GitSource.Id := do
  if !safeRef ref then throw (commandError cfg "EGIT" "Invalid Git revision")
  let raw ← runGit cfg dir #["rev-parse", "--verify", "-q", "--end-of-options", ref ++ "^{commit}"] none (some ref)
  let some sha := id? (← text cfg raw).trimAscii.toString |
    throw (commandError cfg "EGIT" "Expected a Git commit ID")
  unless Package.GitSource.verify ref sha do
    throw (commandError cfg "EGITCHECKOUT" s!"Commit mismatch: expected SHA {ref} and cloned HEAD {sha.text}")
  return sha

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

private def walk (cl : Client) (subdir : String) (pack : Bool) (depth : Nat)
    (prior : Vnpm.Archive.GitModules.Bundle) (dir : String) (node : Child) :
    Run Vnpm.Archive.GitModules.Bundle := do
  let cfg := cl.cfg
  let data ← text cfg (← runGit cfg dir #["ls-tree", "-rlz", "--full-tree", node.commit.text, "--"])
  let tree ← gitResult cfg (layout data)
  let entries := tree.regular.filterMap (select subdir node.mount pack)
  let config := tree.regular.find? (·.name == ".gitmodules")
  let size := if tree.links.isEmpty then 0 else (config.map (·.size)).getD 0
  let some left := prior.balance.reserve (batchSize entries + size) tree.links.size |
    throw (commandError cfg "EFBIG" "Git object or submodule limit exceeded")
  let files ← readBatch cfg dir entries
  let mut next ← gitResult cfg (Vnpm.Archive.GitModules.append {prior with balance := left} entries files)
  if tree.links.isEmpty then return next
  let some config := config | throw (commandError cfg "EGIT" "Missing .gitmodules")
  if size > 1048576 then throw (commandError cfg "EFBIG" "Git submodule configuration is too large")
  match depth with
  | 0 => throw (commandError cfg "EFBIG" "Git submodule recursion limit exceeded")
  | fuel + 1 =>
    for child in ← childPlan cfg dir node.origin node.mount config tree.links do
      let state := next
      next ← GitRemote.withPinned cl child.origin fun repo => do
        let _ ← commit cfg repo child.commit.text
        walk cl subdir pack fuel state repo child
    return next

private def originOf (cfg : Layers) (g : Package.Spec.Git) (dir : String) : Run Origin := do
  match Package.GitRemote.route (cfg.flag "offline") g with
  | .ok (.localStore _) =>
    let real := (← IO.FS.realPath dir).toString
    return .disk (Config.Path.parent real) real
  | .ok (.fetch u) => return .remote u
  | .error _ => throw (commandError cfg "EGIT" "Invalid repository origin")

structure Snapshot where
  doc : Package.Document
  pkg : Json
  blobs : Array Blob
  files : Files

private def readStore (cl : Client) (pack : Bool) (g : Package.Spec.Git)
    (select : List Ref → Run String) (subdir dir : String) (selected : Option String) :
    Run Snapshot := do
  let cfg := cl.cfg
  let path := System.FilePath.mk dir
  unless (← (path / ".git").pathExists) || ((← (path / "objects").isDir) && (← (path / "HEAD").pathExists)) do
    throw (commandError cfg "EGIT" ("Not a local Git repository: " ++ dir))
  let ref ← match selected with
    | some ref => pure ref
    | none => do
      let mut refs := []
      if g.attrs.range.isSome then
        let data ← text cfg (← runGit cfg dir #["show-ref", "--head", "--dereference"])
        refs := (data.splitOn "\n").filterMap readRef
      select refs
  let sha ← commit cfg dir ref
  if cl.command == "cache" && g.attrs.range.isSome then cl.prepareArchive
  let root : Child := ⟨← originOf cfg g dir, "", sha⟩
  let contents ← walk cl subdir pack 12 {balance := ⟨Runtime.Archive.limit, 128⟩} dir root
  let blobs := contents.blobs
  let files := contents.files
  let source := Graph.Location.join (Graph.Location.join dir subdir) "package.json"
  let some raw := files["package.json"]? | throw (CLI.PackageError.missing cfg source)
  let doc ← match Package.decode source (Utf8.decode raw) with
    | .error e => throw (CLI.PackageError.malformed cfg e)
    | .ok doc => pure doc
  let pkg := manifest g sha (Package.Normalize.withBins doc.content)
  return ⟨doc, pkg, blobs, files⟩

/-- The manifest path never comes from a checkout. Only request its blob
    for metadata, and use a bounded batch of all regular blobs for packing. -/
def read (cl : Client) (spec : Package.Spec.Result) (root pack : Bool) : Run Snapshot := do
  let cfg := cl.cfg
  if let some d := Registry.SourcePolicy.check cfg spec root then
    throw (RegistryError.describe cfg d.code d.summary d.detail)
  let .git g := spec.source | throw (commandError cfg "EGIT" "Expected Git source")
  let some subdir := folder g.attrs | throw (commandError cfg "EGIT" "Invalid Git subdirectory")
  -- cache add resolves the named spec before opening a temporary cache.
  let select := selectRef cl g (if cl.command == "cache" then spec.request.name else none)
  let mode := Package.GitRemote.route (cfg.flag "offline") g
  if mode.isOk && (cl.command != "cache" || g.attrs.range.isNone) then cl.prepareArchive
  GitRemote.withStore cl g select (readStore cl pack g select subdir)

def notice (cfg : Layers) (spec : Package.Spec.Result) : String :=
  match spec.source with
  | .git g => String.join (g.attrs.warnings.map (warnTar cfg "npm-package-arg"))
  | _ => ""

def preparation (pkg : Json) : Bool :=
  Package.Update.truthy (pkg.get "workspaces") ||
    ["postinstall", "build", "preinstall", "install", "prepack", "prepare"].any
      (fun key => Package.Update.truthy ((pkg.get "scripts").get key))

end Vnpm.Runtime.GitSource

namespace Vnpm.Runtime.HttpClient

open CLI Config Vnpm.Archive

def Client.gitManifest (cl : Client) (spec : Package.Spec.Result) (root := false) (asDocument := false) :
    IO (Except PackageError Packument) := do
  let notice := GitSource.notice cl.cfg spec
  match ← (GitSource.read cl spec root false).run with
  | .error e => return .error (tarError e notice)
  | .ok s =>
    let data := if asDocument then Package.GitSource.document (cl.cfg.string "tag") s.pkg else s.pkg
    return .ok ⟨data, notice⟩

def Client.gitTarball (cl : Client) (spec : Package.Spec.Result) (node : String)
    (opts : Packlist.Options := {}) (root := false) : IO (Except PackageError Tarball) := do
  let cfg := cl.cfg
  let mut notice := GitSource.notice cfg spec
  let s ← match ← (GitSource.read cl spec root true).run with
    | .error e => return .error (tarError e notice)
    | .ok snapshot => pure snapshot
  let fail := fun msg => tarError (commandError cfg "ENOTSUP" msg) notice
  if !cfg.flag "ignore-scripts" && GitSource.preparation s.pkg then
    return .error (fail "Git preparation requires lifecycle support")
  if !(s.pkg.get "bundleDependencies").items.isEmpty then
    return .error (fail "Bundling dependencies from a Git tree is not supported")
  let (entries, warnings) ← match GitTree.prepare s.doc s.pkg s.blobs s.files opts with
    | .error msg => return .error (tarError (commandError cfg "" msg) notice)
    | .ok result => pure result
  for (key, msg) in warnings do notice := notice ++ warnTar cfg key msg
  let bytes ← match ← Pack.tarball node entries with
    | .error msg => return .error (tarError (commandError cfg "TAR_BAD_ARCHIVE" msg) notice)
    | .ok data => pure data
  let hash ← measure .sha512 bytes
  let origin := s.pkg.text "_from"
  let _ ← DiskCache.put cl.cachePath ("pacote:tarball:" ++ origin) bytes
  return .ok ⟨.measured bytes hash, s.pkg.text "_resolved", origin, notice⟩

end Vnpm.Runtime.HttpClient
