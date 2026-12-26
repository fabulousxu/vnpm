import Lean.Data.Json
import Vnpm.CLI.BufferedOutput
import Vnpm.CLI.Progress
import Vnpm.Runtime.Progress

namespace Tests.DisplayWrites

open Vnpm

-- test/lib/utils/display.js "json output redacts by default". The ordinary
-- output and a caller supplying already formatted text share the same sink.
def jsonRedaction (cfg : Config.Layers) : IO Unit := do
  let id := "550e8400-e29b-41d4-a716-446655440000"
  let doc := Json.obj [("url", .str "https://registry.npmjs.org/"), ("id", .str id)]
  let shown := CLI.Progress.writes cfg (.output ((CLI.Display.redactItem doc).render "  "))
  unless shown.stdout == "{\n  \"url\": \"https://registry.npmjs.org/\",\n  \"id\": \"***\"\n}\n" do
    throw (IO.userError "default JSON output did not hide the identifier")
  let raw := Json.obj [("id", .str id)]
  let inline := CLI.Progress.writes cfg (.output (raw.render "  "))
  unless inline.stdout == "{\n  \"id\": \"" ++ id ++ "\"\n}\n" do
    throw (IO.userError "preformatted output changed at the display sink")
  let nested := Json.arr [.null, .bool false, .num 0, .str id,
    .obj [(id, .str "first"), ("***", .str "last")]]
  unless CLI.Display.redactItem nested ==
      .arr [.null, .bool false, .num 0, .str "***", .obj [("***", .str "last")]] do
    throw (IO.userError "redaction changed types, order or duplicate keys")

private def argument (v : Json) : CLI.Display.Argument :=
  let value := match v.text "type" with
    | "nan" => CLI.Display.Printable.nan
    | "undefined" => .undefined
    | _ => .value (v.get "value")
  if v.get "custom" == .bool true then .custom (fun () => value) else .plain value

/-- Capture the bytes delivered during each input event, including an
    empty result when the host has not loaded the display yet. -/
def probe (input : String) : Lean.Json := Id.run do
  let .ok doc := Json.parse input | return .null
  let mut state : CLI.Display.Buffer := {}
  let mut chunks := #[]
  for row in doc.items do
    let (next,lines) ← match row.text "op" with
      | "buffer" => pure (state.enqueue (argument row), [])
      | "standard" => pure (state.standard (argument row))
      | "load" | "flush" => pure state.flush
      | _ => return .null
    state := next
    chunks := chunks.push (String.join (lines.map (· ++ "\n")))
  return Lean.toJson chunks

-- test/lib/utils/display.js "can buffer output when paused".
private def paused : IO Unit := do
  let before := ({} : CLI.Display.Buffer).enqueue (.plain (.value (.str "Message 1")))
  let (waiting,immediate) := before.standard (.plain (.value (.str "Message 2")))
  let (active,writes) := waiting.flush
  let (finished,last) := active.standard (.custom (fun _ => .value (.str "Message 3\x00")))
  unless immediate == [] && writes == ["Message 1","Message 2"] &&
      last == ["Message 3^@"] && finished.flush.2.isEmpty do
    throw (IO.userError "output appeared before load, twice or in the wrong order")

def run : IO Unit := do
  paused
  -- lib/utils/display.js output.flush and lib/cli/exit-handler.js.
  let cfg : Config.Layers := {streams := ⟨true,true,none⟩, logTarget := some (.file "debug.log")}
  let cfg := cfg.set .cli {bindings := [("progress", .flag true), ("json", .flag true)]}
  jsonRedaction cfg
  let original := CLI.commandError cfg "EDEMO" "first\n中\n\nlast"
  let r := CLI.Progress.writes cfg original
  unless r.before == ["npm error code EDEMO\n","npm error first\n","npm error 中\n",
      "npm error\n","npm error last\n"] && r.stdout == original.stdout &&
      r.after == [CLI.exitLog cfg] && r.code == 1 do
    throw (IO.userError "incorrect log, JSON or footer boundary")
  let (text, code) ← IO.FS.withIsolatedStreams (CLI.Progress.emit cfg original)
  unless text == String.join r.before ++ original.stdout ++ CLI.exitLog cfg && code == 1 &&
      CLI.Progress.messages "" == [] &&
      CLI.Progress.messages "a\n\nβ" == ["a\n","\n","β"] do
    throw (IO.userError "diagnostic writes lost text")
  let events ← IO.mkRef ""
  let terminal : Runtime.Progress.Input :=
    ⟨events.modify (· ++ "pause "), events.modify (· ++ "resume ")⟩
  let task : IO Unit := do
    events.modify (· ++ "child ")
    throw (IO.userError "foreground failure")
  let status ← (terminal.during task).toBaseIO
  let .error (.userError "foreground failure") := status |
    throw (IO.userError "foreground failure was replaced")
  unless (← events.get) == "pause child resume " do
    throw (IO.userError "foreground error or cleanup lost")
  IO.println "Progress write and foreground error tests passed."

end Tests.DisplayWrites
