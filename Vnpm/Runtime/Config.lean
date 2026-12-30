import Vnpm.Config.Dependencies
import Vnpm.Config.CliInput
import Vnpm.Config.Before
import Vnpm.Runtime.Files
import Vnpm.Runtime.NodePath
import Vnpm.Runtime.Progress
import Vnpm.Runtime.Launcher
import Vnpm.Runtime.Workspaces
import Std.Internal.UV.System
import Std.Net.Addr
import Vnpm.Config.Defaults
import Vnpm.Config.Url
import Vnpm.Config.Validation
import Vnpm.CLI.Argv
import Vnpm.CLI.Result

namespace Vnpm.Runtime

open Vnpm.Config

/-- Query the timezone database only for a date with a local clock. Do
    not reinterpret a local time as UTC when the database is unavailable. -/
def prepareValue (key : String) (value : Value) (fromField := false) : IO Value := do
  if key != "before" then return value
  let .text raw := value | return value
  let invalid := if fromField then Value.invalidDate none else value
  let some moment := Before.parse raw | return invalid
  let ms ← match moment with
    | .utc ms => pure ms
    | .wall _ => pure (moment.resolve (← Std.Time.Database.defaultGetLocalZoneRules))
  let some ms := Before.clip ms | return invalid
  let iso := Registry.ReleaseTime.iso ms
  if (Registry.ReleaseTime.fromMillis ms).year ≤ 0 then
    if Before.localYear (← Std.Time.Database.defaultGetLocalZoneRules) ms < 0 then
      return .invalidDate (some iso)
  return .text iso

def prepareDates (values : Bindings) (fromField := false) : IO Bindings := do
  if (values.lookup "before").isNone then return values
  values.mapM fun (k,v) => return (k, ← prepareValue k v fromField)

def cliLayer (ctx : Context) (options : Bindings) : IO (Layer × List (List Value)) := do
  let raw ← prepareDates options
  let (clean,events) := Validation.cleanEvents ctx .cli {bindings := raw}
  let layer := CliInput.expand ctx raw clean
  if layer.declaredKeys.isNone then return (layer,events)
  return ({layer with bindings := ← prepareDates layer.bindings true},events)

/-- File scalars go through parse-field, which creates even an invalid Date.
    Array strings are trimmed and converted only if nopt can parse them. -/
def fileDates (bindings : Bindings) : IO Layer := do
  let bindings ← prepareDates bindings true
  let some before := bindings.lookup "before" | return {bindings}
  if before.slots?.isNone then return {bindings}
  let dates ← before.present.mapM fun value => do
    if let .text raw := value then
      prepareValue "before" (.text (JS.trim raw))
    else if value.slots?.isSome && !value.noPrimitive then
      -- Date.parse stringifies an array but the invalid handler receives
      -- the original value. Keep arrays that did not produce a date.
      let text := JS.trim value.render
      if (Before.parse text).isNone then return value
      prepareValue "before" (.text text)
    else return value
  return {bindings, dateItems := some (before, dates)}

/-- Match npm's nonfatal config reads (missing or inaccessible files). -/
def readConfig (ctx : Context) (path : String) : IO (Except String Layer) := do
  if ← isFile path then
    if let .ok contents ← (IO.FS.readFile path).toBaseIO then
      let doc := Ini.forLoad contents
      if let some error := doc.sparse.error then return .error error
      let layer ← fileDates (parseDocument ctx doc)
      return .ok { layer with
        path := some path, raw := some contents, declaredKeys := some (doc.entries.map Prod.fst)
        declaredPrefix := doc.declaredPrefix }
  return .ok { path := some path }

namespace CaFile

def directory : SetupIssue := ⟨"EISDIR: illegal operation on a directory, read", "EISDIR"⟩

def openIssue (path code reason : String) : SetupIssue :=
  ⟨s!"{code}: {reason}, open '{path}'", code⟩

/-- A missing optional file contributes no error. Keep other failures
    attached to their source until the flattener reaches that key. -/
def failure (path : String) : IO.Error → Option SetupIssue
  | .noFileOrDirectory .. => none
  | .inappropriateType _ 20 _ => some (openIssue path "ENOTDIR" "not a directory")
  | .inappropriateType _ 21 _ => some directory
  | .permissionDenied _ 13 _ => some (openIssue path "EACCES" "permission denied")
  | .invalidArgument _ 40 _ => some (openIssue path "ELOOP" "too many symbolic links encountered")
  | .invalidArgument _ 36 _ => some (openIssue path "ENAMETOOLONG" "name too long")
  | e => some (.plain e.toString)

def attach (layer : Layer) (issue : Option SetupIssue) : Layer :=
  {layer with caFileIssue := issue}

/-- Collect only the local file observation needed during CLI setup.
    Do not open devices or pipes. The HTTP adapter owns use of the file. -/
private def observe (path : String) : IO (Option SetupIssue) := do
  let file := System.FilePath.mk path
  match ← file.metadata.toBaseIO with
  | .error e => return failure path e
  | .ok info =>
    if info.type == .dir then return some directory
    if info.type != .file then return some (.plain s!"Cannot read non-regular file '{path}'")
    match ← (IO.FS.Handle.mk file .read).toBaseIO with
    | .error e => return failure path e
    | .ok _ => return none

def prepare (cfg : Layers) : IO Layers := do
  let mut prepared := cfg
  for src in priority.reverse do
    if src == .defaults then continue
    let some (.text path) := cfg.read src "cafile" | continue
    if path.isEmpty then continue
    let issue ← observe path
    if issue.isSome then
      prepared := prepared.set src (attach (cfg.atSource src) issue)
  return prepared

end CaFile

/-- Node groups the addresses of each interface together, in first-seen
    order. Both runtimes use libuv. Failure leaves only the null choice. -/
def addresses : IO (List String) := do
  let .ok interfaces ← Std.Net.interfaceAddresses.toBaseIO | return []
  let data := interfaces.toList
  let names := (data.map (·.name)).eraseDups
  return names.flatMap fun name => data.filterMap fun entry =>
    if entry.name == name then some entry.address.toString else none

def context : IO Context := do
  let env := (← Std.Internal.UV.System.osEnviron).toList
  let cwd := (← IO.Process.getCurrentDir).toString
  let home ← Std.Internal.UV.System.osHomedir
  let appRoot := Path.systemParent (Path.systemParent (← IO.appPath).toString)
  return { env, cwd, home, appRoot, nodeExe := ← findNode env cwd, localAddresses := ← addresses }

def markers (cwd : String) : IO (List Marker) := do
  let mut result := []
  for path in Path.systemAncestors cwd do
    let packageFile ← isFile (Path.systemAbsolute path "package.json")
    let modulesDir ← (System.FilePath.mk (Path.systemAbsolute path "node_modules")).isDir
    result := { path, packageFile, modulesDir : Marker } :: result
  return result.reverse

structure Loaded where
  ctx : Context
  config : Layers
  paths : Paths
  warnings : List LoadMessage := []
  /-- setEnvs precedes flattening and scope normalization in the reference. -/
  exportConfig : Layers := {}
  /-- Monotonic boundaries bracketing the actual config flattening step. -/
  flattenStart : Nat := 0
  flattenEnd : Nat := 0
  /-- The foreground CLI pauses progress during terminal input. -/
  terminal : Progress.Input := {}
  /-- Cached dry-run passed to Arborist independently of ci's direct read. -/
  ciPreview : Bool := false

/-- Public Npm getter in lib/npm.js. This metadata does not override the
    requested or on-disk lockfile format selected by the installer. -/
def Loaded.lockfileVersion (_ : Loaded) : Nat := 2

/-- Re-evaluate global selection after changes to the loaded config. -/
def Loaded.prefixPath (loaded : Loaded) : String :=
  loaded.paths.base loaded.config.isGlobal

def Loaded.moduleDir (loaded : Loaded) (windows := System.Platform.isWindows) : String :=
  loaded.paths.modulesFor windows loaded.config.isGlobal

def Loaded.binPath (loaded : Loaded) (windows := System.Platform.isWindows) : String :=
  loaded.paths.binFor windows loaded.config.isGlobal

inductive FileTarget where
  | path (name : String)
  | unreadable (value : Value)
  deriving Repr, BEq

/-- File arguments that are arrays or objects are distinct references,
    even if the two sources would format to the same string. -/
def sameRejected (value other : Value) : Bool :=
  match value with
  | .flag _ | .null | .undefined | .number _ => value == other
  | _ => false

/-- The diagnostic interpolates the filename before readFile. Non-path
    arguments that can be printed have the effect of an unreadable file,
    never permission to read a default filename instead. -/
def fileArgument (value : Value) : Except String FileTarget :=
  match value with
  | .text path => .ok (.path path)
  | _ => if value.noPrimitive then .error Validation.conversionError else .ok (.unreadable value)

def fileTarget (cfg : Layers) (key : String) : Except String FileTarget :=
  if key == "globalconfig" && (cfg.atSource .defaults).unassigned key then
    match prefixFile cfg "etc/npmrc" with
    | .ok path => .ok (.path path)
    | .error why => .error why.message
  else fileArgument ((cfg.get key).getD .undefined)

private def conflict? (cfg : Layers) (source : Source) (path : String) : Option String := do
  let prev ← priority.find? (fun src => (cfg.atSource src).path == some path)
  return s!"double-loading config \"{path}\" as \"{source.label}\", previously loaded as \"{prev.label}\""

private def loadFile (ctx : Context) (cfg : Layers) (src : Source) (path : String) :
    IO (Except String Layers) := do
  return (← readConfig ctx path).bind (Validation.loadChecked ctx.env cfg src)

/-- CLI and environment guide discovery. File reads then proceed project → user → global.
    Final effective values are selected in priority order by Layers.find. -/
def load (ctx : Context) (args : CLI.Argv) : IO (Except LoadFailure Loaded) := do
  let streams : OutputStreams := {
    stdoutTTY := ← (← IO.getStdout).isTty, stderrTTY := ← (← IO.getStderr).isTty
    term := ctx.env.lookup "TERM" }
  let layer := defaults ctx (← Launcher.installedVersion ctx.appRoot) streams
  let mut cfg := ({streams} : Layers).set .defaults layer
  match ← loadFile ctx cfg .builtin (Path.systemAbsolute ctx.appRoot "npmrc") with
  | .error message => return .error {message}
  | .ok next => cfg := next
  let (cli,events) ← cliLayer ctx args.options
  let warnings := events.map renderEvent
  match Validation.loadChecked ctx.env cfg .cli cli with
  | .error message => return .error {message}
  | .ok next => cfg := next
  let source := Validation.inputEnvironment ctx cli
  let env := {source with bindings := ← prepareDates source.bindings true}
  match Validation.loadChecked ctx.env cfg .env env with
  | .error message => return .error {message}
  | .ok next => cfg := next
  let explicitPath := match cfg.read .cli "prefix" with
    | some (.text dir) => some dir
    | _ => none
  if let some value := cfg.read .cli "prefix" then
    if value.truthy && explicitPath.isNone then
      return .error {message := (SetupIssue.pathType "paths[0]" value).message}
  let files ← if explicitPath.isSome then pure [] else markers ctx.cwd
  let nearest := localBase ctx.cwd explicitPath files
  let mut ignored := none
  let mut localDir := nearest
  match ← workspaceParent cfg nearest files with
  | .error why => return .error why
  | .ok none => pure ()
  | .ok (some root) =>
    let rc := Path.systemAbsolute nearest ".npmrc"
    if ← isFile rc then ignored := some s!"config ignoring workspace config at {rc}"
    cfg := cfg.set .defaults (Workspaces.implicitLayer (cfg.atSource .defaults) nearest)
    localDir := root
  let project := Path.systemAbsolute localDir ".npmrc"
  if !cfg.isGlobal && project != cfg.string "userconfig" then
    if let some error := conflict? cfg .project project then return .error {message := error}
    match ← loadFile ctx cfg .project project with
    | .error message => return .error {message}
    | .ok next => cfg := next
  for (key,src) in [("userconfig",Source.user),("globalconfig",Source.global)] do
    match fileTarget cfg key with
    | .error reason => return .error {message := reason}
    | .ok (.unreadable value) =>
      if let some prev := priority.find? (fun s => (cfg.atSource s).rejectedPath.any (sameRejected value)) then
        let name := value.render
        let why := s!"double-loading config \"{name}\" as \"{src.label}\", previously loaded as \"{prev.label}\""
        return .error {message := why}
      cfg := loadLayer cfg src {rejectedPath := some value}
    | .ok (.path path) =>
      if let some error := conflict? cfg src path then return .error {message := error}
      match ← loadFile ctx cfg src path with
      | .error message => return .error {message}
      | .ok next => cfg := next
  let exportConfig := resolvePaths cfg
  let flattenStart ← IO.monoMsNow
  cfg := Dependencies.flatten (← CaFile.prepare (normalizeScope exportConfig))
  let flattenEnd ← IO.monoMsNow
  let warnings := loadMessages cfg ctx.env warnings ignored
  return .ok { ctx, config := cfg, paths := ⟨localDir, cfg.string "prefix"⟩, warnings, exportConfig, flattenStart, flattenEnd }

end Vnpm.Runtime
