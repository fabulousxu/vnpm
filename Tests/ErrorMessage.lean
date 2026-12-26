import Lean.Data.Json
import Vnpm.CLI.RegistryError
import Vnpm.Runtime.Trees

namespace Tests.ErrorMessage

open Vnpm CLI CLI.ErrorMessage

private def rows (records : List Row) : Json :=
  .arr (records.map fun r => .arr (.str r.title :: r.args))

def probe (input : String) : Lean.Json := Id.run do
  let .ok data := Json.parse input | return .null
  let er := data.get "error"
  let owner := do
    let uid ← (data.text "uid").toNat?
    let gid ← (data.text "gid").toNat?
    return (uid, gid)
  let manifest := do
    let path ← (data.get "project").string?
    let raw ← (data.get "contents").string?
    return (path, raw)
  let ctx : Context :=
    { command := data.text "command", cache := (data.get "cache").string?, owner, manifest
      windows := data.get "windows" == .bool true, versions := data.get "versions" }
  let m := CLI.ErrorMessage.format ctx er
  let safe := displayFields er
  let result := Json.obj [
    ("summary", rows m.summary), ("detail", rows m.detail),
    ("verbose", .arr (m.verbose.map Json.str)),
    ("message", safe.get "message"), ("stack", safe.get "stack"),
    ("jsonSummary", .str (block m.summary)), ("jsonDetail", .str (block m.detail))]
  let .ok out := Lean.Json.parse result.render | return .null
  return out

def run : IO Unit := do
  -- test/lib/utils/error-message.js: retain the invalid name diagnostics
  -- while masking the package identifier before any terminal or JSON output.
  let cfg := Config.Layers.set {} .cli { bindings := [("json", .flag true)] }
  let id := "http://person:fixture@example.invalid/missing"
  let result := RegistryError.missing cfg "not found" id
  unless result.exitCode == 1 && [result.stdout, result.stderr].all (fun text =>
      text.contains "person:***@example.invalid" && !text.contains "fixture" &&
      text.contains "name can only contain URL-friendly characters") do
    throw (IO.userError "masked 404 package diagnostic")
  let lock := Runtime.graphError cfg "" "/app" ⟨"ENOLOCK", "missing"⟩
  unless lock.exitCode == 1 && lock.stderr.contains "npm error This command requires" &&
      lock.stdout.contains "Original error: missing" do
    throw (IO.userError "missing lock without current command")
  let path := "/app/package.json"
  let raw := "<<<<<<< ours\r\n=======\r\n>>>>>>> theirs\r\n"
  let ctx : Context := { manifest := some (path, raw) }
  let er := Json.obj [("code", .str "EJSONPARSE"), ("message", .str "invalid")]
  let note := CLI.ErrorMessage.format ctx (er.set "path" (.str path))
  unless note.summary.isEmpty && (block note.detail).contains "Merge conflict detected" &&
      !(CLI.ErrorMessage.format ctx er).summary.isEmpty &&
      !(conflict path (some (path, "<<<<<<\n=======\n>>>>>>>"))) do
    throw (IO.userError "JSON merge marker scope")
  IO.println "Structured diagnostics, lock context and redacted 404 output passed."

end Tests.ErrorMessage
