import Std.Sync.Mutex
import Vnpm.CLI.Spinner

namespace Vnpm.Runtime.Progress

open CLI.Spinner

/-- The CLI owns the display. Other callers (including library entrypoints)
    do not install a progress renderer or change their input streams. -/
structure Input where
  pause : IO Unit := pure ()
  resume : IO Unit := pure ()

def Input.during (input : Input) (work : IO α) : IO α := do
  input.pause
  try work finally input.resume

private structure Display where
  state : Std.Mutex State
  unicode : Bool
  err : IO.FS.Stream

private def fragment (err : IO.FS.Stream) (s : String) : IO Unit := do
  if !s.isEmpty then
    err.putStr s
    err.flush

/-- Serialize timer callbacks, output and terminal handoff on the same
    lock. Use the original stream, so control bytes never re-enter write. -/
private def Display.event (d : Display) (kind : Event) (payload : IO Unit := pure ()) :
    IO State := d.state.atomically do
  let r := step d.unicode (← IO.monoMsNow) (← get) kind
  set r.state
  fragment d.err r.before
  payload
  fragment d.err r.after
  return r.state

private def Display.wrap (d : Display) (stream : IO.FS.Stream) : IO.FS.Stream :=
  {stream with
    putStr := fun s => do
      unless s.isEmpty do
        discard <| d.event .write do
          stream.putStr s
          stream.flush
    write := fun bytes => do
      unless bytes.isEmpty do
        discard <| d.event .write do
          stream.write bytes
          stream.flush}

private def Display.listen (d : Display) : IO Unit := do
  repeat
    let s ← d.event .tick
    if s == .closed then return
    let now ← IO.monoMsNow
    let wait := s.next.map (· - now) |>.getD 10
    -- Poll only while the CLI owns a live display. Closing or resuming
    -- need not wait for the full initial 200 ms timeout.
    IO.sleep (max 1 (min 10 wait)).toUInt32

def run (enabled unicode : Bool) (work : Input → IO α) : IO α := do
  unless enabled do return ← work {}
  let out ← IO.getStdout
  let err ← IO.getStderr
  let d : Display := ⟨← Std.Mutex.new (start true (← IO.monoMsNow)), unicode, err⟩
  let input : Input := ⟨discard (d.event .pause), discard (d.event .resume)⟩
  let timer ← IO.asTask (prio := .dedicated) d.listen
  try
    IO.withStdout (d.wrap out) <| IO.withStderr (d.wrap err) (work input)
  finally
    try discard (d.event .close)
    finally
      if let .error e ← IO.wait timer then throw e

end Vnpm.Runtime.Progress
