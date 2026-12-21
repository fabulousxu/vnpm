import Lean.Data.Json
import Vnpm.Lifecycle.Shell
import Vnpm.Config.Export
import Vnpm.Runtime.Config

namespace Tests.EnvironmentProbe

open Vnpm Vnpm.Config

def run (input : String) : IO Lean.Json := do
  let .ok data := Json.parse input | throw (IO.userError "bad export fixture")
  let args := (data.get "args").items.filterMap Json.string?
  let .ok parsed := CLI.Argv.parse args | throw (IO.userError s!"bad argv: {args}")
  let env := (data.get "env").fields.map fun (key, value) => (key, value.string?.getD "")
  let ctx : Context := {
    cwd := data.text "cwd", appRoot := data.text "root",
    nodeExe := data.text "node", home := (env.lookup "HOME").getD "", env }
  let loaded ← match ← Runtime.load ctx parsed with
    | .error err => throw (IO.userError err)
    | .ok loaded => pure loaded
  let npmBin := Path.absolute ctx.appRoot "bin/npm-cli.js"
  let entries := Export.apply ctx loaded.exportConfig loaded.paths npmBin
  return Lean.Json.mkObj (entries.map fun (k,v) => (k, .str v))

def scriptEnv (input : String) : Lean.Json := Id.run do
  let .ok data := Json.parse input | return .null
  let base := (data.get "env").fields.map fun (k,v) => (k, v.string?.getD "")
  let inv : Lifecycle.Invocation := {
    dir := data.text "dir", pkg := data.get "pkg", event := "test", script := "echo hi"
    bins := (data.get "bins").items.filterMap Json.string? }
  let entries := inv.env (data.text "root") base
  return Lean.Json.mkObj (entries.map fun (k,v) => (k, .str v))

end Tests.EnvironmentProbe
