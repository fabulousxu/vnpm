import Lean.Data.Json
import Vnpm.CLI.ExitHandler
import Vnpm.CLI.NodeSupport
import Vnpm.Runtime.Trace

namespace Tests.ExitHandler

open Vnpm Vnpm.CLI.ExitHandler

private def config (d : Json) (cache := "") : Config.Layers :=
  Config.Layers.set {} .cli {bindings := [
    ("loglevel",.text (d.text "level" "notice")), ("cache",.text cache),
    ("json",.flag (d.get "json" == .bool true))]}

/-- test/lib/cli/exit-handler.js, ordinary Error properties and output.buffer. -/
private def diagnostic (d : Json) : Lean.Json :=
  let cfg := config d
  let error := d.get "error"
  let result := failure cfg (d.get "buffer").items error
  Lean.Json.mkObj [("code", Lean.toJson result.exitCode.toNat),
    ("stdout", .str result.stdout), ("stderr", .str result.stderr)]

private def entered (d : Json) : IO Lean.Json := do
  let job ← start (pure (d.get "message").string?)
  discard (IO.wait job)
  return Lean.toJson (← snapshot job)

-- Two independent handshakes allow the test to check the marker while
-- the notice is blocked, and again while the final stderr flush is blocked.
private structure Gate where
  waiting : IO.Promise Bool
  release : IO.Promise Unit

private def gate : IO Gate := do return ⟨← IO.Promise.new, ← IO.Promise.new⟩

private def Gate.pause (g : Gate) : IO Unit := do
  g.waiting.resolve true
  IO.wait g.release.result!

private def notice (d : Json) : IO Lean.Json := IO.FS.withTempDir fun dir => do
  let mode := d.text "mode"
  let failurePath := mode == "record-error"
  let path := dir / "_update-notifier-last-checked"
  if failurePath then IO.FS.createDir path
  let cfg := config d dir.toString
  let release ← IO.Promise.new (α := Unit)
  let job ← start do
    if mode == "late" then IO.wait release.result!
    return (d.get "message").string?
  unless mode == "late" do discard (IO.wait job)
  let events ← IO.mkRef (#[] : Array String)
  let push := fun text => events.modify (·.push text)
  let paused ← IO.mkRef (mode == "uncaught")
  let first ← gate
  let flush ← gate
  let pipe := IO.Error.resourceVanished 32 "broken pipe"
  let sink : Sink := {
    resume := do paused.set false; push "resume"
    notice := fun text => do
      if ← paused.get then throw (IO.userError "notice preceded resume")
      if mode == "blocked" then first.pause
      push ("notice " ++ text)
      if mode == "pipe" then throw pipe
    flushError := do
      if mode == "blocked" then flush.pause
      push "stderr"
      if mode == "late" then
        release.resolve ()
        discard (IO.wait job)
      if mode == "pipe" then throw pipe
    flushOutput := do
      if !failurePath && (← path.pathExists) then push "premature marker"
      push "stdout"
    record := fun dest => do
      unless dest == path.toString do throw (IO.userError "incorrect marker path")
      let file ← IO.FS.Handle.mk path .writeNew
      file.flush
    verbose := fun key text => push (key ++ " " ++ text) }
  let inherited := (d.get "inherited").render.toNat?.map Nat.toUInt32
  let error := if mode == "uncaught" then some none else none
  let worker ← IO.asTask (prio := .dedicated) (finish cfg job sink error inherited)
  if mode == "blocked" then
    for point in [first,flush] do
      let reached ← IO.waitAny [point.waiting.result!, worker.map fun _ => false]
      unless reached do throw (IO.userError "notification flush returned early")
      if ← path.pathExists then throw (IO.userError "recorded while blocked")
      point.release.resolve ()
  let code ← IO.ofExcept (← IO.wait worker)
  let record ← if failurePath then pure "directory"
    else if ← path.pathExists then IO.FS.readFile path
    else pure "absent"
  return Lean.Json.mkObj [("code", Lean.toJson code.toNat), ("events", Lean.toJson (← events.get)),
    ("marker", .str record)]

/-- Exercise the same log destination, clock and final output as an
    embedded command. The harness supplies a fresh prefix with a manifest. -/
private def embedded (d : Json) : IO Lean.Json := do
  let started ← IO.monoMsNow
  let current ← Runtime.context
  let some base := (System.FilePath.mk current.cwd).parent
    | throw (IO.userError "missing fixture parent")
  let cache := (base / "cache").toString
  let ctx : Config.Context := {current with
    home := (base / "home").toString
    appRoot := base.toString
    env := [("PREFIX", (base / "global").toString),
      ("npm_config_cache", cache), ("npm_config_timing", "true")]}
  let active := d.text "kind" == "timers"
  let argv := if active then [] else
    ["--fetch-retries", "0", "--cache", cache, "--loglevel", "silly", "--color", "false", "--timing", "true"]
  let .ok (args, words) := CLI.Argv.parseTraced argv | throw (IO.userError "trace arguments")
  let .ok loaded ← Runtime.load ctx args | throw (IO.userError "trace config")
  unless loaded.paths.localPrefix == (base / "prefix").toString &&
      loaded.config.string "cache" == cache && loaded.config.flag "timing" do
    throw (IO.userError "unisolated trace paths or timing disabled")
  let (loaded, some session) ← Runtime.Trace.prepare loaded args words started .embedded
    | throw (IO.userError "missing embedded session")
  let since ← IO.monoMsNow
  let mut clock := session.clock
  if active then
    for name in ["foo", "bar"] do
      let epoch := (← Std.Time.Timestamp.now).toMillisecondsSinceUnixEpoch.val.toNat
      clock := clock.start name epoch
  let session := {session with clock, command := some "root"}
  let result ← if active then
      Runtime.Trace.finish loaded session {} since []
    else Runtime.Trace.finishFailure loaded session (d.get "error") [] since []
  (← IO.getStderr).putStr result.stderr
  return Lean.Json.mkObj [("code", Lean.toJson result.exitCode.toNat),
    ("stdout", .str result.stdout), ("id", .str session.dest.id)]

def probe (raw : String) : IO Lean.Json := do
  let .ok d := Json.parse raw | throw (IO.userError "invalid exit case")
  match d.text "kind" with
  | "error" => return diagnostic d
  | "debug" | "timers" => embedded d
  | "entry" => entered d
  | "notice" => notice d
  | "engine" => return Lean.toJson (CLI.NodeSupport.warning (d.text "version"))
  | _ => throw (IO.userError "unknown exit case")

def run : IO Unit := do
  unless inferred "Error: EBADTHING Something happened" == some "EBADTHING" &&
      inferred "EBADTHING2" == some "EBADTHING" && (inferred "x EBADTHING").isNone &&
      (inferred "Error: E").isNone && (inferred "Error: Eä").isNone &&
      status (.obj [("errno",.num 127),("code",.num 404)]) == 127 &&
      status (.obj [("errno",.num 0),("code",.num 404)]) == 1 &&
      status (.obj [("code",.num 404)]) == 404 &&
      !consume none true true && !consume (some "update") false true &&
      !consume (some "update") true false && consume (some "update") true true do
    throw (IO.userError "exit handler code, fields or notification timing")
  IO.println "Exit handler error codes, status precedence and notification consumption passed."

end Tests.ExitHandler
