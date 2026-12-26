import Vnpm.Runtime.TraceLog
import Vnpm.Runtime.Node
import Vnpm.CLI.ExitHandler

namespace Vnpm.Runtime.Trace

open Config CLI CLI.Trace System

def directory (cfg : Layers) : FilePath :=
  let custom := cfg.string "logs-dir"
  if custom.isEmpty then FilePath.mk (cfg.string "cache") / "_logs" else custom

/-- Try the requested path first. A regular file at the destination
    gives EEXIST, while one above the destination gives ENOTDIR. -/
def ensureDirectory (dir : FilePath) : IO (Option IO.Error) := do
  if ← dir.isDir then return none
  let attempt ← (IO.FS.createDir dir).toBaseIO
  let result ← match attempt with
    | .error (.noFileOrDirectory ..) => (IO.FS.createDirAll dir).toBaseIO
    | other => pure other
  match result with
  | .ok _ => return none
  | .error e => return if ← dir.isDir then none else some e

private def regular (path : FilePath) : IO Bool := do
  let .ok info ← path.symlinkMetadata.toBaseIO | return false
  return info.type == .file && info.numLinks == 1

/-- Log directories are assumed stable during the operation. Only regular
    singly linked files in a real directory are candidates. -/
def cleanup (cfg : Layers) (dir : FilePath)
    (remove : FilePath → IO Unit := IO.FS.removeFile) : IO (List Event) := do
  let limit := LogLimit.read cfg
  if (limit? cfg).isNone && limit != .nan then return []
  unless trustedForCleanup cfg do return []
  let failed := cleanupFailure limit.enabled dir.toString
  match ← dir.symlinkMetadata.toBaseIO with
  | .error err => return failed err
  | .ok metadata =>
    unless metadata.type == .dir do
      if metadata.type == .symlink then return []
      match ← dir.readDir.toBaseIO with
      | .error err => return failed err
      | .ok _ => return []
  let files ← match ← dir.readDir.toBaseIO with
    | .error err => return failed err
    | .ok files => pure files
  let current := (file? cfg.logTarget).bind (FilePath.mk · |>.fileName)
  let mut names := []
  for file in files do
    if logName file.fileName && (← regular file.path) then names := file.fileName :: names
  let some (amount, old) := rotation limit current names | return []
  let mut events := [event .silly "logfile" s!"start cleaning logs, removing {amount} files"]
  for file in old do
    let path := dir / file
    if ← regular path then
      match ← (remove path).toBaseIO with
      | .ok _ | .error (.noFileOrDirectory ..) => pure ()
      | .error err =>
        let message := fileMessage err "unlink" path.toString
        events := logEvent .silly "logfile" [.value (.str "error removing log file"),
          .value (.str path.toString), .value (.str message)] :: events
  return events.reverse

structure Session where
  dest : Destination
  start : Nat
  version : String
  args : Arguments
  command : Option String
  early : Bool
  events : List Event
  delayed : List Event
  clock : Clock

/-- A failed directory expression never yields a filename or an open
    handle. A printable value is used only for the terminal footer. -/
def rejectedTarget (enabled : Bool) (value : Value) : Option LogTarget :=
  if enabled && !value.noPrimitive then some (.failed value.render) else none

def failedDirectory (cfg : Layers) (dir : FilePath) : Option LogTarget :=
  match invalidLogs? cfg with
  | some value => rejectedTarget true value
  | none => some (.failed dir.toString)

/-- A successful usage request returns synchronously, before npm's
    asynchronous log cleanup can run. A rejected request awaits the error
    handler. Neither path starts a command timer. -/
inductive Usage where
  | execute | display | rejected
  deriving BEq

def usage (loaded : Loaded) (args : Argv) (cmd : Option String) : Usage := Id.run do
  if !requestsUsage loaded.config args then return .execute
  let some doc := cmd.bind (lookupDoc? "") | return .rejected
  let .ok cfg := (validateCommand loaded doc).2 | return .rejected
  if (workspaceConflict? cfg).isSome then return .rejected
  match route (requestsUsage cfg args) doc (args.command.headD "") args.command.tail with
  | .help .. => return .display
  | .invalid .. => return .rejected
  | .run .. => return .execute

/-- A short startup path has no trace session or buffered prelude. -/
private def shortWarning (loaded : Loaded) : IO Unit := do
  let cfg := loaded.config
  unless visible (displayLevel cfg) false .warn do return
  let .ok version ← nodeVersion loaded.ctx | return
  let some text := NodeSupport.warning version | return
  let stream ← IO.getStderr
  stream.putStr (Display.format (terminal cfg (event .warn "cli" text)))
  stream.flush

/-- An embedded command can load the same config and logging facilities
    without running the Node CLI bootstrap or its engine check. -/
inductive Launch where
  | cli | embedded
  deriving BEq

def prepare (loaded : Loaded) (parsed : Argv) (words : List String) (start : Nat)
    (launch : Launch := .cli) :
    IO (Loaded × Option Session) := do
  let cfg := loaded.config
  let dir := directory cfg
  let invalid := invalidLogs? cfg
  let timing := cfg.flag "timing"
  let mode := displayLevel cfg
  let limit := LogLimit.read cfg
  let enabled := limit.enabled
  let invalidLimit := limit == .invalid
  let reportDir := enabled || limit == .nan
  let cmd := parsed.command.head?.bind resolve?
  let completion := cmd == some "completion"
  let hasCommand := !(parsed.command.head?.getD "").isEmpty
  if (setupFailure loaded).isSome then return (loaded, none)
  let badExtension := !parsed.isVersion && (misplacedExtension cfg).isSome
  let cache := cachePath? loaded parsed
  let early := cache.isNone
  let action := if early || invalidLimit || invalid.isSome then Usage.rejected else usage loaded parsed cmd
  let cleanLogs := !completion && action != .display
  if early && !timing && !visible mode false .info then
    if launch == .cli then shortWarning loaded
    let cfg := if reportDir && badExtension then {cfg with logTarget := failedDirectory cfg dir}
      else cfg
    return ({ loaded with config := cfg }, none)
  let beforeCache ← IO.monoMsNow
  let cacheWarnings ← match cache with
    | none => pure []
    | some path => pure (failureLog .cache path (← ensureDirectory path))
  let afterCache ← IO.monoMsNow
  if !enabled && !early && !timing && !visible mode false .info then
    if launch == .cli then shortWarning loaded
    if cleanLogs && invalid.isNone && !invalidLimit then let _ ← cleanup cfg dir
    let cfg := if reportDir then {cfg with logTarget := failedDirectory cfg dir} else cfg
    return ({loaded with config := cfg}, none)
  let id ← nextId
  let version := (← nodeVersion loaded.ctx).toOption.getD "unknown"
  let path := CLI.Launcher.scriptPath loaded.ctx.appRoot
  let script ← if ← isFile path then pure path else Launcher.scriptEntry loaded.ctx.appRoot
  let mut events := match launch with
    | .cli => prelude cfg loaded.ctx.nodeExe script version loaded.paths.localPrefix
    | .embedded => configEvents cfg loaded.paths.localPrefix
  if timing then
    events := events ++ [timed "npm:load:configload" start loaded.flattenStart,
      timed "config:load:flatten" loaded.flattenStart loaded.flattenEnd]
  let mut dest : Destination := {id}
  let mut buffered := 0
  let mut args := hidden
  if !early then
    events := events ++ cacheWarnings
    if timing then events := events ++ [timed "npm:load:mkdirpcache" beforeCache afterCache]
    if enabled then
      let beforeLogs ← IO.monoMsNow
      match invalid with
      | none => events := events ++ failureLog .directory dir.toString (← ensureDirectory dir)
      | some value =>
        let issue := SetupIssue.pathType "path" value true
        events := events ++ [event .verbose "logfile"
          ("could not create logs-dir: " ++ typeMessage issue)]
      if timing then events := events ++ [timed "npm:load:mkdirplogs" beforeLogs (← IO.monoMsNow)]
  if !early && !invalidLimit then
    let beforeTitle ← IO.monoMsNow
    args := arguments parsed.positional words
    events := events ++ title args
    if timing then events := events ++ [timed "npm:load:setTitle" beforeTitle (← IO.monoMsNow)]
    if let some value := invalid then
      dest := {dest with target := rejectedTarget reportDir value}
    else if !completion then
      dest ← reserve dir id enabled {timing}
      if limit == .nan then dest := {dest with target := failedDirectory cfg dir}
      let limit := ((cfg.get "logs-max").map Value.render).getD "10"
      let location := dir / (dest.id ++ "-")
      events := events ++ [event .verbose "logfile" s!"logs-max:{limit} dir:{location}"]
      buffered := events.length
      if let some (file, err) := dest.failure then
        events := events ++ failureLog .openFile file.toString (some err)
      events := events ++ [event .verbose "logfile" ((file? dest.target).getD "no logfile created")]
  else if reportDir && badExtension then
    dest := {dest with target := failedDirectory cfg dir}
  let cfg := {cfg with logTarget := dest.target, traceId := some dest.id}
  let ready := !early && !invalidLimit && invalid.isNone
  if ready then events := events ++ (forceEvent? cfg).toList
  if timing then events := events ++ [timed "npm:load" start (← IO.monoMsNow)]
  if ready then events := events ++ (dashEvent? parsed words).toList
  let mut delayed := []
  if ready && cleanLogs && hasCommand then
    let cleaned ← cleanup cfg dir
    let completed := cleaned ++ [event .silly "logfile" "done cleaning log files"]
    -- With no debug stream, npm's async readdir completes after the
    -- initial command validation messages. A log file records its own
    -- cleanup as part of the prelude.
    if !enabled then delayed := completed else events := events ++ completed
  if !(← writeRecords dest 0 events buffered) then
    events := events ++ (← dest.issue).toList
    dest := {id := dest.id, target := some (.failed dir.toString)}
  let cfg := {cfg with logTarget := dest.target, traceId := some dest.id}
  let text := String.join (events.map (terminal cfg))
  if !text.isEmpty then
    let stream ← IO.getStderr
    stream.putStr (Display.format text)
    stream.flush
  let skipTotal := !badExtension && (early ||
    (launch == .cli && !hasCommand && invalid.isNone && !invalidLimit))
  let timer := if action == .execute then commandName? parsed cmd else none
  let epoch := (← Std.Time.Timestamp.now).toMillisecondsSinceUnixEpoch.val.toNat
  let clock := Clock.init (epoch - ((← IO.monoMsNow) - start))
  return ({loaded with config := cfg}, some ⟨dest, start, version, args, timer, skipTotal, events, delayed, clock⟩)

def writeTiming (cfg : Layers) (session : Session) (events : List Event)
    (unfinished : Json.Fields) (metadata? : Option Json := none) : IO Event := do
  let path := directory cfg / (session.dest.id ++ "-timing.json")
  let msg := timingFile cfg session.dest.id session.args events unfinished (some (← session.dest.files)) metadata?
  try
    let out ← IO.FS.Handle.mk path .writeNew
    out.putStr msg
    out.flush
    return event .info "timing" s!"Timing info written to: {path}"
  catch e =>
    let err := fileMessage e "open" path.toString
    return event .warn "timing" ("could not write timing file: " ++ err)

def finish (loaded : Loaded) (session : Session) (result : Result) (since : Nat)
    (nested : List Event) (diagnostics : Option (List Event) := none) : IO Result := do
  let now ← IO.monoMsNow
  let cfg := loaded.config
  let footer := exitLog cfg
  let printed := !footer.isEmpty && result.stderr.endsWith footer
  let body := if printed then (result.stderr.dropEnd footer.length).toString else result.stderr
  let commands := nested ++ session.command.toList.map fun cmd => closeCommand nested cmd since now
  let timers := commands.filter fun ev => ev.level != .timing || cfg.flag "timing"
  let duration := now - session.start
  let (clock, ended) := session.clock.stop "npm" (session.clock.origin + duration)
  let closing := if session.early then [] else
    (ended.toList.filter fun ev => ev.level != .timing || cfg.flag "timing") ++ clock.off.unfinished
  let os ← Std.Internal.UV.System.osUname
  let last := conclude cfg loaded.ctx.cwd (os.sysname ++ " " ++ os.release)
    session.version result.exitCode
  -- If formatting a failed directory itself throws, npm runs its exit
  -- diagnostics a second time without a printable logfile footer.
  let limit := LogLimit.read cfg
  let repeated := limit == .invalid || (!limit.nonpositive && (invalidLogs? cfg).any Value.noPrimitive)
  let last := if result.exitCode != 0 && repeated then last ++ last else last
  let code := result.errorCode
  let mut failure := []
  if code.startsWith "E" && code.toList.all (fun c => c.isUpper || c.isDigit || c == '_') then
    failure := [event .error "code" code]
  if session.args != hidden then
    if let some why := result.errorUsage then failure := failure ++ [event .error "" (redact why)]
    failure := failure ++ result.errorDetails.map (fun (title, text) => event .error title (redact text))
  let showFooter := printed || (cfg.string "loglevel" == "silent" && !code.isEmpty)
  let extra := if showFooter then [event .error "" (exitMessage cfg)] else []
  let edits := result.configEdits.filterMap settingEvent
  let records := edits ++ timers ++ diagnostics.getD failure ++ closing
  let first ← writeRecords session.dest session.events.length records
  let mut info := []
  if cfg.flag "timing" && !session.early && (invalidLogs? cfg).isNone &&
      (misplacedExtension cfg).isNone && limit != .invalid then
    let elapsed := (ended.bind (·.elapsed)).getD duration
    info := [← writeTiming cfg session (session.events ++ timers ++ closing) (clock.pending elapsed)]
  let wrote ← writeRecords session.dest (session.events.length + records.length) (info ++ last ++ extra)
  let done := closing ++ (← session.dest.issue).toList ++ info
  session.dest.off
  let wrote := first && wrote
  let cfg := if wrote then cfg else {cfg with logTarget := some (.failed (directory cfg).toString)}
  let stderr := String.join (session.delayed.map (terminal cfg)) ++
    insertTiming body result.beforeTiming (String.join (timers.map (terminal cfg))) ++
    String.join ((done ++ last).map (terminal cfg)) ++ (if printed then exitLog cfg else "")
  return {result with stderr}

/-- End an embedded command with an ordinary, unclassified Error. Preserve
    verbose properties in the debug file even if the terminal hides them. -/
def finishFailure (loaded : Loaded) (session : Session) (error : Json)
    (buffer : List Json) (since : Nat) (nested : List Event) : IO Result :=
  finish loaded session (ExitHandler.failure loaded.config buffer error) since nested
    (some (ExitHandler.logs error))

end Vnpm.Runtime.Trace
