import Vnpm.Runtime.Files
import Vnpm.Runtime.Workspaces
import Std.Internal.UV.System
import Vnpm.Config.Input
import Vnpm.CLI.Argv
import Vnpm.CLI.Result

namespace Vnpm.Runtime

open Vnpm.Config

/-- Match npm's nonfatal config reads (missing or inaccessible files). -/
def readConfig (ctx : Context) (path : String) : IO Layer := do
  let bindings ← if ← isFile path then do
      match ← (IO.FS.readFile path).toBaseIO with
      | .ok contents => pure (parseFile ctx contents)
      | .error _ => pure []
    else pure []
  return { bindings, path := some path }

private def findNode (env : Environment) (cwd : String) : IO String := do
  for dir in ((env.lookup "PATH").getD "").splitOn ":" do
    let candidate := Path.absolute (Path.absolute cwd dir) "node"
    if ← isFile candidate then
      if let .ok path ← (IO.FS.realPath candidate).toBaseIO then return path.toString
  return (← IO.appPath).toString

def context : IO Context := do
  let env := (← Std.Internal.UV.System.osEnviron).toList
  let cwd := (← IO.Process.getCurrentDir).toString
  let home ← Std.Internal.UV.System.osHomedir
  let appRoot := Path.parent (Path.parent (← IO.appPath).toString)
  return { env, cwd, home, appRoot, nodeExe := ← findNode env cwd }

def markers (cwd : String) : IO (List Marker) := do
  let mut result := []
  for path in Path.ancestors cwd do
    let packageFile ← isFile (Path.absolute path "package.json")
    let modulesDir ← (System.FilePath.mk (Path.absolute path "node_modules")).isDir
    result := { path, packageFile, modulesDir : Marker } :: result
  return result.reverse

structure Loaded where
  ctx : Context
  config : Layers
  paths : Paths
  warnings : List String := []

private def defaults (ctx : Context) : Bindings :=
  [("prefix", .text ctx.defaultPrefix), ("userconfig", .text (Path.absolute ctx.home ".npmrc")),
   ("cache", .text (Path.absolute ctx.home ".npm")), ("loglevel", .text "notice"),
   ("logs-max", .text "10"), ("location", .text "user"), ("global", .flag false),
   ("json", .flag false), ("npm-version", .text CLI.npmVersion),
   ("registry", .text "https://registry.npmjs.org/")]

private def cliLayer (ctx : Context) (entries : Bindings) : Layer × List String := Id.run do
  let mut keep : Bindings := []
  let mut warnings : List String := []
  let mut seen := []
  for (key, value) in entries do
    let kind := kinds.lookup key
    if seen.contains key && !(kind.any Kind.multiple) then continue
    seen := key :: seen
    let problem := match kind, value with
      | some .path, .flag _ | some .nullablePath, .flag _ => some "valid filesystem path"
      | _, .text s => if key == "location" && !["global", "user", "project"].contains s then
          some "one of: global, user, project" else none
      | _, _ => none
    if let some description := problem then
      let quoted := match value with
        | .text s => (Lean.Json.str s).compress
        | _ => value.render
      warnings := s!"invalid config {key}={quoted} set in command line options" ::
        s!"invalid config Must be {description}" :: warnings
    else
      keep := (key, field ctx key value) :: keep
  return (⟨keep.reverse, none⟩, warnings)

private def conflict? (cfg : Layers) (source : Source) (path : String) : Option String := do
  let prev ← priority.find? (fun src => (cfg.atSource src).path == some path)
  return s!"double-loading config \"{path}\" as \"{source.label}\", previously loaded as \"{prev.label}\""

/-- CLI and environment guide discovery. File reads then proceed project → user → global.
    Final effective values are selected in priority order by Layers.find. -/
def load (ctx : Context) (args : CLI.Argv) : IO (Except String Loaded) := do
  let mut cfg := ({} : Layers).set .defaults { bindings := defaults ctx }
  cfg := cfg.set .builtin (← readConfig ctx (Path.absolute ctx.appRoot "npmrc"))
  let (cli, warnings) := cliLayer ctx args.options
  cfg := (cfg.set .cli cli).set .env { bindings := fromEnvironment ctx }
  let explicitPath := match cfg.read .cli "prefix" with
    | some (.text dir) => some dir
    | _ => none
  let files ← if explicitPath.isSome then pure [] else markers ctx.cwd
  let nearest := localBase ctx.cwd explicitPath files
  let mut warnings := warnings
  let mut localDir := nearest
  match ← workspaceParent cfg nearest files with
  | .error why => return .error why
  | .ok none => pure ()
  | .ok (some root) =>
    let rc := Path.absolute nearest ".npmrc"
    if ← isFile rc then warnings := warnings ++ [s!"config ignoring workspace config at {rc}"]
    cfg := cfg.set .defaults (Workspaces.implicitLayer (cfg.atSource .defaults) nearest)
    localDir := root
  let project := Path.absolute localDir ".npmrc"
  if !cfg.isGlobal && project != cfg.string "userconfig" then
    if let some error := conflict? cfg .project project then return .error error
    cfg := cfg.set .project (← readConfig ctx project)
  let user := cfg.string "userconfig"
  if let some error := conflict? cfg .user user then return .error error
  cfg := cfg.set .user (← readConfig ctx user)
  let system := cfg.string "globalconfig" (Path.absolute (cfg.string "prefix") "etc/npmrc")
  if let some error := conflict? cfg .global system then return .error error
  cfg := cfg.set .global (← readConfig ctx system)
  return .ok { ctx, config := cfg, paths := ⟨localDir, cfg.string "prefix"⟩, warnings }

end Vnpm.Runtime
