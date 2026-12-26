import Vnpm.Runtime.GitSource
import Vnpm.Runtime.Tarball
import Vnpm.Cache.Search
import Vnpm.Runtime.CacheVerify
import Vnpm.Runtime.Trees
import Vnpm.Runtime.PackageFacts
import Vnpm.Data.StringKeys

namespace Vnpm.CacheCommand

open CLI Config Vnpm.Runtime Cache Search System

def cachePath (cfg : Layers) := FilePath.mk (cfg.string "cache") / "_cacache"

def context (loaded : Loaded) : Package.Spec.Context :=
  ⟨loaded.ctx.cwd, loaded.ctx.home⟩

/-- cacache's readdirOrEmpty treats ENOENT and ENOTDIR as an empty
    bucket. Keep symlink refusal and unrelated errors from DiskCache. -/
def listEntries (root : FilePath) : IO Index := do
  for dir in [root, root / "index-v5"] do
    match ← (DiskCache.type? dir).toBaseIO with
    | .ok none | .ok (some .file) | .error (.inappropriateType ..) => return {}
    | .error e => throw e
    | _ => pure ()
  DiskCache.entries root

def listing (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  let root := cachePath cfg
  let entries ← listEntries root
  let keys := entries.toList.map Prod.fst
  let mut selected := if args.isEmpty then keys else []
  for arg in args do
    let parsed ← match Package.Spec.parse (context loaded) arg with
      | .ok value => pure value
      | .error e => return commandError cfg e.code e.message
    if parsed.type == "tag" && !parsed.request.rawSpec.isEmpty then
      return usageError cfg doc "" "Cannot list cache keys for a tagged package."
    let q := filterFor parsed.request
    if let some err := patternError q.name then return commandError cfg "" err
    let mut downloads := []
    for key in keys.filter (packument q) do
      let some entry := entries[key]? | continue
      let .ok data ← DiskCache.read root entry.integrity | continue
      let some text := String.fromUTF8? data.data | continue
      let .ok manifest := Json.parseFile text | continue
      downloads := declared q manifest ++ downloads
    selected := (matching q keys downloads ++ selected).eraseDups
  return {stdout := String.join ((Collate.sortBy selected id).map (· ++ "\n"))}

def npxPackages (ctx : Package.Spec.Context) (color : Bool) (tree : Graph.Tree) (pkg : Json) :
    Option (List String) := do
  let cyan := paint color "36" "39"
  let blue := paint color "34" "39"
  let child := fun name => tree.node? (Graph.Location.dependency "" name)
  let mut lines := []
  if Package.Update.truthy (pkg.get "_npx") then
    let .arr specs := (pkg.get "_npx").get "packages" | none
    for spec in specs do
      let raw ← spec.string?
      let parsed ← (Package.Spec.parse ctx raw).toOption
      let label := "- " ++ cyan raw
      if parsed.type == "directory" then
        lines := label :: lines
      else
        let node ← child (← parsed.request.name)
        lines := (label ++ " (" ++ blue node.pkgid ++ ")") :: lines
    return "packages:" :: lines.reverse
  for (dep, _) in (pkg.get "dependencies").fields do
    let node ← child dep
    lines := ("- " ++ cyan (if node.isLink then node.realpath else node.pkgid)) :: lines
  return "packages: (unknown)" :: "dependencies:" :: lines.reverse

def npxInfo (loaded : Loaded) (path : FilePath) (key : String) (pkg : Option Json) : IO String := do
  let color := loaded.config.stdoutColor
  let blue := paint color "34" "39"
  let mut details := none
  if let some pkg := pkg then
    if let .ok tree ← loadVirtual {root := path.toString, home := loaded.ctx.home} then
      details := npxPackages (context loaded) color tree pkg
  let label := if details.isSome then paint color "32" "39" "valid" else paint color "31" "39" "invalid"
  let lines := [label ++ " npx cache entry with key " ++ blue key, "location: " ++ blue path.toString]
  return String.intercalate "\n" (lines ++ details.getD []) ++ "\n\n"

def npx (loaded : Loaded) (doc : CommandDoc) (action : String) (requested : List String) : IO Result := do
  let cfg := loaded.config
  if action == "info" && requested.isEmpty then return usageError cfg doc
  let root := FilePath.mk (cfg.string "cache") / "_npx"
  if action == "rm" && requested.isEmpty then
    unless cfg.flag "force" do return usageError cfg doc "" "Please use --force to remove entire npx cache"
    unless cfg.flag "dry-run" do
      DiskCache.removeTree root
      return {}
  unless ← DiskCache.directory root [] do return .output "npx cache does not exist"
  let names ← listNames root
  let keys := (Json.object (names.map (·, Json.null))).fields.map Prod.fst
  let wanted := if action == "ls" then [] else requested
  let selected ← match expandKeys keys wanted with
    | .ok ks => pure ks
    | .error msg => return usageError cfg doc "" msg
  let mut out := ""
  for key in selected do
    let path := root / key
    if action == "rm" then
      out := out ++ s!"Removing npx key at {path}\n"
      unless cfg.flag "dry-run" do DiskCache.removeNpx root key
      continue
    let pkg ← if (← DiskCache.type? path) == some .dir then do
        let _ ← DiskCache.type? (path / "package.json")
        pure ((← readDocument cfg path.toString).toOption.map (·.content))
      else pure none
    if action == "ls" then
      let text := match pkg with
        | none => "(empty/invalid)"
        | some p =>
          if Package.Update.truthy (p.get "_npx") then
            String.intercalate ", " (((p.get "_npx").get "packages").items.map Inspect.asString)
          else "(unknown)"
      out := out ++ key ++ ": " ++ text ++ "\n"
    else out := out ++ (← npxInfo loaded path key pkg)
  return {stdout := out}

def cleanMessage : String :=
  "As of npm@5, the npm cache self-heals from corruption issues by treating integrity mismatches as cache misses.\n" ++
  "As a result, data extracted from the cache is guaranteed to be valid.\n" ++
  "If you want to make sure everything is consistent, use `npm cache verify` instead.\n" ++
  "Deleting the cache can only make npm go slower, and is not likely to correct any problems you may be encountering!\n\n" ++
  "On the other hand, if you're debugging an issue with the installer, or race conditions that depend on the timing " ++
  "of writing to an empty cache, you can use `npm install --cache /tmp/empty-cache` to use a temporary cache " ++
  "instead of removing the actual one.\n\n" ++
  "If you're sure you want to delete the entire cache, rerun this command with --force."

def clean (cfg : Layers) (keys : List String) : IO Result := do
  let root := cachePath cfg
  if keys.isEmpty then
    unless cfg.flag "force" do return commandError cfg "" cleanMessage
    DiskCache.removeTree root
    return {}
  let mut out := ""
  for key in keys do
    unless ← DiskCache.removeKey root key do
      let label := paint cfg.logColor "94" "39" "cache"
      return {stdout := out, stderr := logLines cfg "warn" (label ++ " Not Found: " ++ key)}
    out := out ++ "Deleted: " ++ key ++ "\n"
  return {stdout := out}

def verifyCache (loaded : Loaded) : IO Result := do
  let root := cachePath loaded.config
  let home := loaded.ctx.home
  let path := if root.toString.startsWith home then "~" ++ (root.toString.drop home.length).toString
    else root.toString
  let start ← DiskCache.clock
  let stats ← DiskCache.verifyAll root
  return .output (stats.report path ((← DiskCache.clock) - start).toNat)

def registryTarget (cfg : Layers) (ctx : Package.Spec.Context) (arg : String) :
    Option Package.Spec.Request := do
  let spec ← (Package.Spec.parse ctx arg).toOption
  guard (Registry.SourcePolicy.check cfg spec true).isNone
  match spec.source with
  | .registry _ => some spec.request
  | .alias target _ => some target
  | _ => none

/-- Independent metadata keys on one registry can be processed a phase at a
    time. Repeated keys may read data from earlier writes. Leave those and
    mixed sources on the original per-argument path. -/
def registryBatch (cfg : Layers) (ctx : Package.Spec.Context) (args : List String) :
    Option (List Package.Spec.Request) :=
  (args.mapM (registryTarget cfg ctx)).filter fun targets =>
    let keys := targets.map fun t => (HttpClient.packumentRequest cfg t false).url
    1 < targets.length &&
      targets.all (fun t => HttpClient.registry cfg t.scope? == HttpClient.registry cfg) &&
      StringKeys.distinct keys == keys

abbrev RegistryStep (α : Type) := Except Result (Package.Spec.Request × α)

def lookup (cl : HttpClient.Client) (target : Package.Spec.Request) (full := false) :
    IO (RegistryStep HttpClient.Packument) := do
  match ← cl.manifest target full with
  | .error e => return .error e.result
  | .ok packet => return .ok (target, packet)

def download (cl : HttpClient.Client) : RegistryStep HttpClient.Packument → IO (RegistryStep String)
  | .error err => pure (.error err)
  | .ok (target, packet) => do
    match ← cl.registryTarball target packet.data with
    | .error e => return .error {e.result with stderr := packet.notice ++ e.result.stderr}
    | .ok blob => return .ok (target, packet.notice ++ blob.notice)

def refresh (cl : HttpClient.Client) : RegistryStep String → IO Result
  | .error err => pure err
  | .ok (target, notice) => do
    match ← cl.manifest target true with
    | .error e => return {e.result with stderr := notice ++ e.result.stderr}
    | .ok second => return {stderr := notice ++ second.notice}

private def addRegistry (cl : HttpClient.Client) (target : Package.Spec.Request) : IO Result := do
  refresh cl (← download cl (← lookup cl target))

def addOne (cl : HttpClient.Client) (spec : Package.Spec.Result) : IO Result := do
  if let some d := Registry.SourcePolicy.check cl.cfg spec true then
    return RegistryError.describe cl.cfg d.code d.summary d.detail
  match spec.source with
  | .registry _ => addRegistry cl spec.request
  | .alias target _ => addRegistry cl target
  | .remote url =>
    match ← cl.remoteTarball spec url with
    | .error e => return e.result
    | .ok first =>
      match ← cl.remoteManifest spec url with
      | .error e => return {e.result with stderr := first.notice ++ e.result.stderr}
      | .ok packet => return {stderr := first.notice ++ packet.notice}
  | .path file =>
    if file.archive then
      match ← cl.fileTarball file with
      | .error e => return e.result
      | .ok first =>
        match ← cl.fileManifest file with
        | .error e => return {e.result with stderr := first.notice ++ e.result.stderr}
        | .ok packet => return {stderr := first.notice ++ packet.notice}
    -- cache.add calls pacote.tarball.stream without a tree or Arborist.
    return commandError cl.cfg "" "DirFetcher requires either a tree or an Arborist constructor to pack"
  | .git _ =>
    match ← cl.gitManifest spec true with
    | .error err => return err.result
    | .ok packet =>
      let err := commandError cl.cfg "" "GitFetcher requires an Arborist constructor to pack a tarball"
      return {err with stderr := packet.notice ++ err.stderr}

def combine (results : List Result) : Result :=
  let result := (results.find? (·.exitCode != 0)).getD {}
  let notices := String.join (results.filterMap fun r =>
    if r.exitCode == 0 then some r.stderr else none)
  {result with stderr := notices ++ result.stderr}

/-- Process a phase in argument order. On rejection, finish only the other
    requests that fit into the same socket window. This models request
    admission, not the completion timing of concurrent cache writes. -/
def runQueue {α β : Type} (width : Nat) (request : α → IO (Except Result β))
    (jobs : List α) (done : Array β := #[]) : IO (Except Result (List β)) := do
  match jobs with
  | [] => return .ok done.toList
  | job :: rest =>
    match ← request job with
    | .ok value => runQueue width request rest (done.push value)
    | .error err =>
      for queued in rest.take (width - 1) do discard (request queued)
      return .error err

/-- npm queues independent compact lookups before a 404 can trigger a full
    read. Keep order within each queue. A terminal error stops later phases. -/
def addBatch (cl : HttpClient.Client) (targets : List Package.Spec.Request) : ExceptT Result IO Result := do
  let width := max 1 (HttpClient.number cl.cfg "maxsockets" 15)
  let initial ← ExceptT.mk <| runQueue width (fun target => do
    match ← cl.firstManifest target with
    | none => return .ok (target, none)
    | some (.ok packet) => return .ok (target, some packet)
    | some (.error err) => return .error err.result) targets
  let ready := initial.filterMap fun (target, packet) => packet.map (target, ·)
  let retries := initial.filterMap fun (target, packet) => if packet.isNone then some target else none
  let retried ← ExceptT.mk <| runQueue width (fun t => lookup cl t true) retries
  let blobs ← ExceptT.mk <| runQueue width (fun entry => download cl (.ok entry)) (ready ++ retried)
  let results ← ExceptT.mk <| runQueue width (fun blob => do
    let result ← refresh cl (.ok blob)
    return if result.exitCode == 0 then .ok result else .error result) blobs
  return combine results

def add (loaded : Loaded) (args : List String) : IO Result := do
  let cfg := loaded.config
  let cl ← match ← HttpClient.client loaded "cache" with
    | .error e => return commandError cfg e.code e.message
    | .ok cl => pure cl
  if let some targets := registryBatch cfg (context loaded) args then
    match ← (addBatch cl targets).run with
    | .ok result | .error result => return result
  let results ← args.mapM fun arg =>
    match Package.Spec.parse (context loaded) arg with
      | .error e => pure (commandError cfg e.code e.message)
      | .ok spec => addOne cl spec
  return combine results

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  match args with
  | "ls" :: rest => listing loaded doc rest
  | "clean" :: keys | "rm" :: keys | "clear" :: keys => clean loaded.config keys
  | "verify" :: _ | "check" :: _ => verifyCache loaded
  | "npx" :: ("rm" :: keys) => npx loaded doc "rm" keys
  | "npx" :: ("ls" :: keys) => npx loaded doc "ls" keys
  | "npx" :: ("info" :: keys) => npx loaded doc "info" keys
  | "add" :: arg :: rest => add loaded (arg :: rest)
  | ["add"] => return usageError loaded.config doc "" "First argument to `add` is required"
  | _ => return usageError loaded.config doc

end Vnpm.CacheCommand
