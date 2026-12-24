import Vnpm.CLI.TraceError
import Vnpm.CLI.Display
import Vnpm.Runtime.Node
import Vnpm.Runtime.Stamp

namespace Vnpm.Runtime.Trace

open Config CLI CLI.Trace System

def directory (cfg : Layers) : FilePath :=
  let custom := cfg.string "logs-dir"
  if custom.isEmpty then FilePath.mk (cfg.string "cache") / "_logs" else custom

def nextId : IO String := do return ((← nowISO).replace ":" "_").replace "." "_"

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

structure Destination where
  id : String
  target : Option LogTarget := none
  handle : Option IO.FS.Handle := none
  failure : Option (FilePath × IO.Error) := none

/-- Never append to a pre-existing path. In particular a symlink or an
    invocation started in the same millisecond cannot take over this log. -/
def reserve (dir : FilePath) (id : String) (enabled : Bool) : IO Destination := do
  if !enabled then return {id}
  let mut id := id
  for _ in [:128] do
    let path := dir / (id ++ "-debug-0.log")
    match ← (IO.FS.Handle.mk path .writeNew).toBaseIO with
    | .ok handle => return {id, target := some (.file path.toString), handle := some handle}
    | .error (.alreadyExists ..) =>
      -- The public identifier has only millisecond resolution. A tight loop
      -- retries the very same name and loses logs under simultaneous starts.
      IO.sleep 1
      id ← nextId
    | .error err => return {id, target := some (.failed dir.toString), failure := some (path, err)}
  return {id, target := some (.failed dir.toString)}

private def regular (path : FilePath) : IO Bool := do
  let .ok info ← path.symlinkMetadata.toBaseIO | return false
  return info.type == .file && info.numLinks == 1

/-- Log directories are assumed stable during the operation. Only regular
    singly linked files in a real directory are candidates. -/
def cleanup (cfg : Layers) (dir : FilePath) : IO (List Event) := do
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
      if let .error _ ← (IO.FS.removeFile path).toBaseIO then
        events := event .silly "logfile" ("error removing log file " ++ file) :: events
  return events.reverse

def writeRecords (dest : Destination) (start : Nat) (events : List Event) : IO Bool := do
  let some out := dest.handle | return true
  try
    for ev in events, index in [start:start + events.length] do
      out.putStr (Display.format (record index ev))
    out.flush
    return true
  catch _ => return false

structure Session where
  dest : Destination
  start : Nat
  version : String
  args : Arguments
  command : Option String
  early : Bool
  events : List Event
  delayed : List Event

/-- A failed directory expression never yields a filename or an open
    handle. A printable value is used only for the terminal footer. -/
def rejectedTarget (enabled : Bool) (value : Value) : Option LogTarget :=
  if enabled && !value.noPrimitive then some (.failed value.render) else none

def failedDirectory (cfg : Layers) (dir : FilePath) : Option LogTarget :=
  match invalidLogs? cfg with
  | some value => rejectedTarget true value
  | none => some (.failed dir.toString)

def prepare (loaded : Loaded) (parsed : Argv) (words : List String) (start : Nat) :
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
  if early && !timing && !visible mode false .info then
    let cfg := if reportDir && badExtension then {cfg with logTarget := failedDirectory cfg dir}
      else cfg
    return ({ loaded with config := cfg }, none)
  let beforeCache ← IO.monoMsNow
  let cacheWarnings ← match cache with
    | none => pure []
    | some path => pure (failureLog .cache path (← ensureDirectory path))
  let afterCache ← IO.monoMsNow
  if !enabled && !early && !timing && !visible mode false .info then
    if !completion && invalid.isNone && !invalidLimit then let _ ← cleanup cfg dir
    let cfg := if reportDir then {cfg with logTarget := failedDirectory cfg dir} else cfg
    return ({loaded with config := cfg}, none)
  let id ← nextId
  let version := (← nodeVersion loaded.ctx).toOption.getD "unknown"
  let path := CLI.Launcher.scriptPath loaded.ctx.appRoot
  let script ← if ← isFile path then pure path else Launcher.scriptEntry loaded.ctx.appRoot
  let mut events := prelude cfg loaded.ctx.nodeExe script version
  if timing then
    events := events ++ [timed "npm:load:configload" start loaded.flattenStart,
      timed "config:load:flatten" loaded.flattenStart loaded.flattenEnd]
  let mut dest : Destination := {id}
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
      dest ← reserve dir id enabled
      if limit == .nan then dest := {dest with target := failedDirectory cfg dir}
      let limit := ((cfg.get "logs-max").map Value.render).getD "10"
      let location := dir / (dest.id ++ "-")
      events := events ++ [event .verbose "logfile" s!"logs-max:{limit} dir:{location}"]
      if let some (file, err) := dest.failure then
        events := events ++ failureLog .openFile file.toString (some err)
      events := events ++ [event .verbose "logfile" ((file? dest.target).getD "no logfile created")]
  else if reportDir && badExtension then
    dest := {dest with target := failedDirectory cfg dir}
  let cfg := {cfg with logTarget := dest.target, traceId := some dest.id}
  if timing then events := events ++ [timed "npm:load" start (← IO.monoMsNow)]
  let mut delayed := []
  if !early && !invalidLimit && invalid.isNone && !completion && hasCommand then
    let cleaned ← cleanup cfg dir
    let completed := cleaned ++ [event .silly "logfile" "done cleaning log files"]
    -- With no debug stream, npm's async readdir completes after the
    -- initial command validation messages. A log file records its own
    -- cleanup as part of the prelude.
    if !enabled then delayed := completed else events := events ++ completed
  if !(← writeRecords dest 0 events) then
    dest := {id := dest.id, target := some (.failed dir.toString)}
  let cfg := {cfg with logTarget := dest.target, traceId := some dest.id}
  let text := String.join (events.map (terminal cfg))
  if !text.isEmpty then
    let stream ← IO.getStderr
    stream.putStr (Display.format text)
    stream.flush
  let skipTotal := !badExtension && (early || (!hasCommand && invalid.isNone && !invalidLimit))
  return ({loaded with config := cfg}, some ⟨dest, start, version, args, cmd, skipTotal, events, delayed⟩)

private def writeTiming (cfg : Layers) (session : Session) (events : List Event) : IO Event := do
  let path := directory cfg / (session.dest.id ++ "-timing.json")
  let msg := timingFile cfg session.dest.id session.args events
  try
    let out ← IO.FS.Handle.mk path .writeNew
    out.putStr msg
    out.flush
    return event .info "timing" s!"Timing info written to: {path}"
  catch e =>
    let err := fileMessage e "open" path.toString
    return event .warn "timing" ("could not write timing file: " ++ err)

def finish (loaded : Loaded) (session : Session) (result : Result) (since : Nat)
    (nested : List Event) : IO Result := do
  let now ← IO.monoMsNow
  let cfg := loaded.config
  let footer := exitLog cfg
  let printed := !footer.isEmpty && result.stderr.endsWith footer
  let body := if printed then (result.stderr.dropEnd footer.length).toString else result.stderr
  let mut timers := []
  let mut done := []
  if cfg.flag "timing" && !session.early then
    let endTime := timed "npm" session.start (← IO.monoMsNow)
    if (invalidLogs? cfg).isSome || (misplacedExtension cfg).isSome || LogLimit.read cfg == .invalid then
      done := [endTime]
    else
      timers := nested ++ session.command.toList.map (fun cmd => timed ("command:" ++ cmd) since now)
      done := [endTime, ← writeTiming cfg session (session.events ++ timers ++ [endTime])]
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
  let records := edits ++ timers ++ failure ++ done ++ last ++ extra
  let wrote ← writeRecords session.dest session.events.length records
  let cfg := if wrote then cfg else {cfg with logTarget := some (.failed (directory cfg).toString)}
  let stderr := String.join (session.delayed.map (terminal cfg)) ++
    insertTiming body result.beforeTiming (String.join (timers.map (terminal cfg))) ++
    String.join ((done ++ last).map (terminal cfg)) ++ (if printed then exitLog cfg else "")
  return {result with stderr}

end Vnpm.Runtime.Trace
