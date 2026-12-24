import Vnpm.Config.Dependencies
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

/-- File scalars go through parse-field, which creates even an invalid Date.
    Array strings are trimmed and converted only if nopt can parse them. -/
def fileDates (bindings : Bindings) : IO Layer := do
  let bindings ← prepareDates bindings true
  let some (.sequence xs) := bindings.lookup "before" | return {bindings}
  let dates ← xs.mapM fun slot => do
    let .text raw := Value.ofSlot slot | return Value.ofSlot slot
    prepareValue "before" (.text (JS.trim raw))
  return {bindings, dateItems := some (xs, dates)}

/-- Match npm's nonfatal config reads (missing or inaccessible files). -/
def readConfig (ctx : Context) (path : String) : IO (Except String Layer) := do
  if ← isFile path then
    if let .ok contents ← (IO.FS.readFile path).toBaseIO then
      let doc := Ini.decode contents
      if let some error := doc.sparse.error then return .error error
      let layer ← fileDates (parseDocument ctx doc)
      return .ok { layer with path := some path, raw := some contents }
  return .ok { path := some path }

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
  warnings : List String := []
  /-- setEnvs precedes flattening and scope normalization in the reference. -/
  exportConfig : Layers := {}
  /-- Monotonic boundaries bracketing the actual config flattening step. -/
  flattenStart : Nat := 0
  flattenEnd : Nat := 0
  /-- The foreground CLI pauses progress during terminal input. -/
  terminal : Progress.Input := {}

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

/-- CLI and environment guide discovery. File reads then proceed project → user → global.
    Final effective values are selected in priority order by Layers.find. -/
def load (ctx : Context) (args : CLI.Argv) : IO (Except LoadFailure Loaded) := do
  let streams : OutputStreams := {
    stdoutTTY := ← (← IO.getStdout).isTty, stderrTTY := ← (← IO.getStderr).isTty
    term := ctx.env.lookup "TERM" }
  let layer := defaults ctx (← Launcher.installedVersion ctx.appRoot) streams
  let mut cfg := ({streams} : Layers).set .defaults layer
  match ← readConfig ctx (Path.systemAbsolute ctx.appRoot "npmrc") with
  | .error reason => return .error {message := reason}
  | .ok layer => cfg := loadLayer cfg .builtin layer
  let options ← prepareDates args.options
  let (cli, warnings) := Validation.clean ctx .cli { bindings := options }
  let env := Validation.visibleEnv cli { bindings := ← prepareDates (fromEnvironment ctx) true }
  cfg := loadLayer (loadLayer cfg .cli cli) .env env
  let explicitPath := match cfg.read .cli "prefix" with
    | some (.text dir) => some dir
    | _ => none
  let files ← if explicitPath.isSome then pure [] else markers ctx.cwd
  let nearest := localBase ctx.cwd explicitPath files
  let mut warnings := warnings
  let mut localDir := nearest
  match ← workspaceParent cfg nearest files with
  | .error why => return .error why
  | .ok none => pure ()
  | .ok (some root) =>
    let rc := Path.systemAbsolute nearest ".npmrc"
    if ← isFile rc then warnings := warnings ++ [s!"config ignoring workspace config at {rc}"]
    cfg := cfg.set .defaults (Workspaces.implicitLayer (cfg.atSource .defaults) nearest)
    localDir := root
  let project := Path.systemAbsolute localDir ".npmrc"
  if !cfg.isGlobal && project != cfg.string "userconfig" then
    if let some error := conflict? cfg .project project then return .error {message := error}
    match ← readConfig ctx project with
    | .error reason => return .error {message := reason}
    | .ok layer => cfg := loadLayer cfg .project layer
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
      match ← readConfig ctx path with
      | .error reason => return .error {message := reason}
      | .ok layer => cfg := loadLayer cfg src layer
  if let .error message := Validation.checkSources cfg then return .error {message := message}
  let exportConfig := resolvePaths cfg
  let flattenStart ← IO.monoMsNow
  cfg := Dependencies.flatten (normalizeScope exportConfig)
  let flattenEnd ← IO.monoMsNow
  for src in [Source.builtin, .cli, .env, .project, .user, .global] do
    warnings := warnings ++ deprecationWarnings (cfg.atSource src)
  return .ok { ctx, config := cfg, paths := ⟨localDir, cfg.string "prefix"⟩, warnings, exportConfig, flattenStart, flattenEnd }

end Vnpm.Runtime
