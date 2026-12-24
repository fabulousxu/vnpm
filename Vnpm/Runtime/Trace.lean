import Vnpm.CLI.Trace
import Vnpm.CLI.Display
import Vnpm.Runtime.Node
import Vnpm.Runtime.Stamp

namespace Vnpm.Runtime.Trace

open Config CLI CLI.Trace System

def directory (cfg : Layers) : FilePath :=
  let custom := cfg.string "logs-dir"
  if custom.isEmpty then FilePath.mk (cfg.string "cache") / "_logs" else custom

def nextId : IO String := do return ((← nowISO).replace ":" "_").replace "." "_"

structure Destination where
  id : String
  target : Option LogTarget := none
  handle : Option IO.FS.Handle := none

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
    | .error _ => break
  return {id, target := some (.failed dir.toString)}

private def regular (path : FilePath) : IO Bool := do
  let .ok info ← path.symlinkMetadata.toBaseIO | return false
  return info.type == .file && info.numLinks == 1

/-- Log directories are assumed stable during the operation. Only regular
    singly linked files in a real directory are candidates. -/
def cleanup (cfg : Layers) (dir : FilePath) : IO (List Event) := do
  let some limit := limit? cfg | return []
  unless trustedForCleanup cfg do return []
  let .ok metadata ← dir.symlinkMetadata.toBaseIO | return []
  unless metadata.type == .dir do return []
  let .ok files ← dir.readDir.toBaseIO | return []
  let current := (file? cfg.logTarget).bind (FilePath.mk · |>.fileName)
  let mut names := []
  for file in files do
    if logName file.fileName && (← regular file.path) then names := file.fileName :: names
  let old := retire current limit names
  let mut events := []
  if !old.isEmpty then
    events := [event .silly "logfile" s!"start cleaning logs, removing {old.length} files"]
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

def prepare (loaded : Loaded) (parsed : Argv) (words : List String) (start : Nat) :
    IO (Loaded × Option Session) := do
  let cfg := loaded.config
  let dir := directory cfg
  let timing := cfg.flag "timing"
  let mode := cfg.string "loglevel"
  let enabled := limit? cfg != some 0
  let cmd := parsed.command.head?.bind resolve?
  let versionOnly := parsed.isVersion
  let completion := cmd == some "completion"
  let hasCommand := !(parsed.command.head?.getD "").isEmpty
  let badLevel := !((domains.lookup "loglevel").getD []).contains mode
  if badLevel then return (loaded, none)
  let badExtension := (cfg.find "extension-file").any fun (src,value) =>
    value != .null && ![Source.cli, .project, .defaults].contains src
  let early := versionOnly || badExtension
  if early && !timing && !visible mode false .info then
    let cfg := if enabled && badExtension then {cfg with logTarget := some (.failed dir.toString)}
      else cfg
    return ({ loaded with config := cfg }, none)
  if !enabled && !early && !timing && !visible mode false .info then
    if !completion then let _ ← cleanup cfg dir
    return (loaded, none)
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
    let beforeCache ← IO.monoMsNow
    let _ ← (IO.FS.createDirAll (cfg.string "cache")).toBaseIO
    let beforeLogs ← IO.monoMsNow
    if timing then events := events ++ [timed "npm:load:mkdirpcache" beforeCache beforeLogs]
    if enabled then
      let _ ← (IO.FS.createDirAll dir).toBaseIO
      if timing then events := events ++ [timed "npm:load:mkdirplogs" beforeLogs (← IO.monoMsNow)]
    let beforeTitle ← IO.monoMsNow
    args := arguments parsed.positional words
    events := events ++ title args
    if timing then events := events ++ [timed "npm:load:setTitle" beforeTitle (← IO.monoMsNow)]
    unless completion do
      dest ← reserve dir id enabled
      let limit := ((cfg.get "logs-max").map Value.render).getD "10"
      let location := dir / (dest.id ++ "-")
      events := events ++ [event .verbose "logfile" s!"logs-max:{limit} dir:{location}",
        event .verbose "logfile" ((file? dest.target).getD "no logfile created")]
  else if enabled && badExtension then
    dest := {dest with target := some (.failed dir.toString)}
  let cfg := {cfg with logTarget := dest.target, traceId := some dest.id}
  if timing then events := events ++ [timed "npm:load" start (← IO.monoMsNow)]
  if !early && !completion && hasCommand then
    let cleaned ← cleanup cfg dir
    events := events ++ cleaned ++ [event .silly "logfile" "done cleaning log files"]
  if !(← writeRecords dest 0 events) then
    dest := {id := dest.id, target := some (.failed dir.toString)}
  let cfg := {cfg with logTarget := dest.target, traceId := some dest.id}
  let text := String.join (events.map (terminal cfg))
  if !text.isEmpty then
    let stream ← IO.getStderr
    stream.putStr (Display.format text)
    stream.flush
  return ({loaded with config := cfg}, some ⟨dest, start, version, args, cmd, early || !hasCommand, events⟩)

private def writeTiming (cfg : Layers) (session : Session) (events : List Event) : IO Event := do
  let path := directory cfg / (session.dest.id ++ "-timing.json")
  let msg := timingFile cfg session.dest.id session.args events
  try
    let out ← IO.FS.Handle.mk path .writeNew
    out.putStr msg
    out.flush
    return event .info "timing" s!"Timing info written to: {path}"
  catch e =>
    let err := if let .noFileOrDirectory .. := e then s!"Error: ENOENT: no such file or directory, open '{path}'"
      else e.toString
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
    timers := nested ++ session.command.toList.map (fun cmd => timed ("command:" ++ cmd) since now)
    let endTime := timed "npm" session.start (← IO.monoMsNow)
    done := [endTime, ← writeTiming cfg session (session.events ++ timers ++ [endTime])]
  let os ← Std.Internal.UV.System.osUname
  let last := conclude cfg loaded.ctx.cwd (os.sysname ++ " " ++ os.release)
    session.version result.exitCode
  let code := result.errorCode
  let mut failure := []
  if code.startsWith "E" && code.toList.all (fun c => c.isUpper || c.isDigit || c == '_') then
    failure := [event .error "code" code]
  if session.args != hidden then
    if let some why := result.errorUsage then failure := failure ++ [event .error "" (redact why)]
    failure := failure ++ result.errorDetails.map (fun (title, text) => event .error title (redact text))
  let showFooter := printed || (cfg.string "loglevel" == "silent" && !code.isEmpty)
  let extra := if showFooter then [event .error "" (exitMessage cfg)] else []
  let records := timers ++ failure ++ done ++ last ++ extra
  let wrote ← writeRecords session.dest session.events.length records
  let cfg := if wrote then cfg else {cfg with logTarget := some (.failed (directory cfg).toString)}
  let stderr := String.join (timers.map (terminal cfg)) ++ body ++
    String.join ((done ++ last).map (terminal cfg)) ++ (if printed then exitLog cfg else "")
  return {result with stderr}

end Vnpm.Runtime.Trace
