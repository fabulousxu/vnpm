import Vnpm.CLI.Diagnostics
import Vnpm.Config.Display
import Vnpm.Runtime.Node
import Vnpm.Runtime.Manifest

namespace Vnpm.ConfigCommand

open CLI Config Vnpm.Runtime

def get (cfg : Layers) (keys : List String) : Result :=
  match cfg.getLines keys with
  | .ok lines => .output (String.intercalate "\n" lines)
  | .error key => commandError cfg "" s!"The {key} option is protected, and cannot be retrieved in this way"

def displayValue (key : String) (value : Json) : String :=
  if protectedKey key then key ++ " = (protected)" else
    let text := match value with
      | .str s => Json.quote (redact s)
      | _ => redact value.render
    key ++ " = " ++ text

def sourcePath (src : Source) (layer : Layer) : String :=
  match src with
  | .defaults => "default values"
  | .env => "environment"
  | .cli => "command line options"
  | _ => layer.path.getD ""

private def sortKeys (keys : List String) : List String :=
  let order := fun (s : String) => if s.startsWith "_" then "0" ++ s else
    if s.startsWith "/" || s.startsWith "@" then "1" ++ s else "2" ++ s.toLower
  keys.mergeSort fun a b => order a <= order b

private def layerLines (cfg : Layers) (src : Source) : List String :=
  let layer := cfg.atSource src
  let keys := if src == .defaults then displayOrder.filter (layer.keys.contains ·)
    else sortKeys layer.keys
  if keys.isEmpty then [] else
    let lines := keys.map fun key =>
      let text := displayValue key (layer.asJson key)
      let origin := ((cfg.find key).map Prod.fst).getD src
      if origin == src then text else s!"; {text} ; overridden by {origin.label}"
    [s!"; \"{src.label}\" config from {sourcePath src layer}", ""] ++ lines ++ [""]

private def proxyLines (env : Environment) : List String := Id.run do
  let mut seen := []
  let mut lines := []
  for (key, value) in env do
    let k := key.toLower
    if ["http_proxy", "https_proxy", "proxy", "no_proxy"].contains k && !seen.contains k then
      seen := k :: seen
      lines := s!"; {key} = {Json.quote (redact value)}" :: lines
  if lines.isEmpty then return []
  return ["; environment-related config", ""] ++ lines.reverse ++ [""]

def listText (loaded : Loaded) (version : String) (pkg : Json) : String := Id.run do
  let cfg := loaded.config
  let long := cfg.flag "long"
  let mut lines := []
  for src in priority.reverse do
    if src != .defaults || long then lines := lines ++ layerLines cfg src
  if !long then
    let ctx := loaded.ctx
    lines := lines ++ proxyLines ctx.env ++ [
      "; node bin location = " ++ ctx.nodeExe, "; node version = " ++ version,
      "; npm local prefix = " ++ loaded.paths.localPrefix, "; npm version = " ++ npmVersion,
      "; cwd = " ++ ctx.cwd, "; HOME = " ++ (ctx.env.lookup "HOME").getD "undefined",
      "; Run `npm config ls -l` to show all defaults.", ""]
  if let .obj fields := pkg.get "publishConfig" then
    let entries := (sortKeys (fields.map Prod.fst)).map fun key =>
      displayValue key ((fields.lookup key).getD .null)
    let path := Path.absolute loaded.paths.localPrefix "package.json"
    lines := lines ++ [s!"; \"publishConfig\" from {path}",
      "; This set of config values will be used at publish-time.", ""] ++ entries
  return (String.intercalate "\n" lines).trimAscii.toString

def list (loaded : Loaded) (allowJson : Bool) : IO Result := do
  let cfg := loaded.config
  if allowJson && cfg.flag "json" then return .output (cfg.publicJson.render "  ")
  let version ← if cfg.flag "long" then pure "" else
    match ← nodeVersion loaded.ctx with
    | .ok version => pure version
    | .error msg => return commandError cfg "" msg
  let pkg ← if cfg.isGlobal then pure Json.null else
    pure ((← readPackage loaded.paths.localPrefix).toOption.getD .null)
  return .output (listText loaded version pkg)

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  let actions := if doc.name == "get" then "get" :: args else args
  match actions with
  | ["get"] => list loaded false
  | "get" :: keys => return get cfg keys
  | "ls" :: _ | "list" :: _ => list loaded true
  | ["set"] | ["delete"] | ["del"] | ["rm"] => return usageError cfg doc
  | action :: _ =>
    if ["set", "delete", "del", "rm", "fix", "edit"].contains action then
      return .failure s!"vnpm: config {action} is not implemented"
    return usageError cfg doc
  | [] => return usageError cfg doc

end Vnpm.ConfigCommand
