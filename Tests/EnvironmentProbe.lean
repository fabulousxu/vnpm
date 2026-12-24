import Lean.Data.Json
import Vnpm.Lifecycle.Shell
import Vnpm.Config.Export
import Vnpm.Config.LogLimit
import Vnpm.Runtime.Config

namespace Tests.EnvironmentProbe

open Vnpm Vnpm.Config

def logLimit (input : String) : Lean.Json := Id.run do
  let .ok (.arr [.str size,value]) := Json.parse input | return .null
  let some length := size.toNat? | return .null
  let cap := LogLimit.ofValue (Value.ofJson value)
  let removal := match cap.removal length with
    | some (text,n) => Lean.Json.arr #[.str text,Lean.toJson n]
    | none => .null
  return .arr #[.bool cap.enabled,.bool cap.nonpositive,removal]

def winPaths (input : String) : Lean.Json := Id.run do
  let .ok (.arr [.str cwd,.arr args]) := Json.parse input | return .null
  let segments := args.filterMap Json.string?
  let dir := WinPath.resolve cwd [] segments
  let paths : Paths := ⟨dir,dir⟩
  return Lean.toJson (dir :: paths.modulesFor true false :: paths.modulesFor true true ::
    WinPath.ancestors dir)

def winFields (input : String) : Lean.Json := Id.run do
  let .ok (.arr [.str cwd,.str home,.str node,.obj vars,.str value]) := Json.parse input | return .null
  let env := vars.map fun (key, value) => (key, value.string?.getD "")
  let ctx : Context := {cwd, home, nodeExe := node, appRoot := cwd, env}
  return Lean.toJson [ctx.windowsField (JS.trim value),ctx.windowsPrefix]

def defaultPaths (input : String) : Lean.Json := Id.run do
  let .ok (.arr [.str cwd,.str platform,.str node,.obj vars]) := Json.parse input | return .null
  let env := vars.map fun (key, value) => (key, value.string?.getD "")
  let ctx : Context := {cwd, appRoot := cwd, nodeExe := node, home := (env.lookup "HOME").getD "", env}
  let windows := platform == "win32"
  let dir := ctx.prefixFor windows
  let cfg := resolvePaths (({} : Layers).set .defaults
    {bindings := [("prefix",.text dir),("globalconfig",.null),("global-ignore-file",.null)]})
  return Lean.toJson [ctx.rawPrefix windows, cfg.string "prefix", cfg.string "globalconfig",
    cfg.string "global-ignore-file"]

def run (input : String) : IO Lean.Json := do
  let .ok data := Json.parse input | throw (IO.userError "bad export fixture")
  let args := (data.get "args").items.filterMap Json.string?
  let .ok parsed := CLI.Argv.parse args | throw (IO.userError s!"bad argv: {args}")
  let env := (data.get "env").fields.map fun (key, value) => (key, value.string?.getD "")
  let ctx : Context := {
    cwd := data.text "cwd", appRoot := data.text "root",
    nodeExe := data.text "node", home := (env.lookup "HOME").getD "", env }
  let loaded ← match ← Runtime.load ctx parsed with
    | .error err => throw (IO.userError err.message)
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
