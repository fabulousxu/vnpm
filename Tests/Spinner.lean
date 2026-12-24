import Vnpm.CLI.Spinner
import Vnpm.Data.Json
import Lean.Data.Json

namespace Tests.Spinner

open Vnpm Vnpm.CLI.Spinner

def parse : String → Option Event
  | "tick" => some .tick
  | "write" => some .write
  | "pause" => some .pause
  | "resume" => some .resume
  | "close" => some .close
  | _ => none

def probe (input : String) : Lean.Json := Id.run do
  let .ok (.arr [.bool unicode,.arr events]) := Json.parse input | return .null
  let mut s := start true 0
  let mut rows := #[]
  for event in events do
    let .arr [time,.str name] := event | return .null
    let some atMs := time.render.toNat? | return .null
    let some kind := parse name | return .null
    let r := step unicode atMs s kind
    let text := r.before ++ (if kind == .write then "W" else "") ++ r.after
    rows := rows.push (Lean.toJson (text, r.state.next))
    s := r.state
  return .arr rows

def run : IO Unit := do
  -- lib/utils/display.js Progress load, write, input.start, input.end and off.
  let s := start true 11
  let on := step true 211 s .tick
  let later := step true 288 on.state .write
  unless step true 210 s .tick == ⟨s,"",""⟩ && on == ⟨.active 1 211 291,"","⠙"⟩ &&
      later == ⟨.active 1 211 368,clear,"⠙"⟩ &&
      step true 291 later.state .write == ⟨.active 2 291 371,clear,"⠹"⟩ do
    throw (IO.userError "progress start and interval refresh")
  let wrapped := step false 350 (.active 3 220 350) .tick
  let stop := step false 360 wrapped.state .pause
  let resume := step false 3999 stop.state .resume
  unless wrapped == ⟨.active 0 350 480,clear,"-"⟩ && stop == ⟨.paused,clear,""⟩ &&
      step false 3700 stop.state .tick == ⟨.paused,"",""⟩ &&
      resume == ⟨.active 1 3999 4129,"","\\"⟩ &&
      step false 4000 resume.state .close == ⟨.closed,clear,""⟩ &&
      step false 5000 (start false 1) .resume == ⟨.closed,"",""⟩ do
    throw (IO.userError "progress rollover and child handoff")
  IO.println "Terminal progress timer tests passed."

end Tests.Spinner
