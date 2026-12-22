import Vnpm.CLI.Diagnostics
import Vnpm.Config.Display
import Vnpm.Runtime.Node
import Vnpm.Runtime.Manifest
import Vnpm.Runtime.ConfigFile
import Vnpm.Config.Validation

namespace Vnpm.ConfigCommand

open CLI Config Vnpm.Runtime

def get (loaded : Loaded) (keys : List String) : IO Result := do
  let cfg := loaded.config
  let lines ← match cfg.getLines keys with
    | .ok lines => pure lines
    | .error key => return commandError cfg "" s!"The {key} option is protected, and cannot be retrieved in this way"
  if keys.contains "before" then
    if let some (.text value) := cfg.get "before" then
      let date ← match Registry.ReleaseTime.millis value with
        | none => pure "Invalid Date"
        | some ms => match ← nodeLocalDate loaded.ctx ms with
          | .ok text => pure text
          | .error why => return commandError cfg "" why
      let label := if keys.length > 1 then "before=" else ""
      return .output (String.intercalate "\n" (keys.zipWith (fun key line =>
        if key == "before" then label ++ date else line) lines))
  return .output (String.intercalate "\n" lines)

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

private def layerLines (cfg : Layers) (src : Source) : List String :=
  let layer := cfg.atSource src
  let keys := if src == .defaults then displayOrder.filter (layer.keys.contains ·)
    else sortKeys layer.keys
  if keys.isEmpty then [] else
    let lines := keys.map fun key =>
      let text := displayValue key (layer.asJson key src)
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
      "; npm local prefix = " ++ loaded.paths.localPrefix, "; npm version = " ++ cfg.toolVersion,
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

private def editWarnings (loaded : Loaded) (layer : Layer) (operation : Edit.Operation) : IO String := do
  let .set changes := operation | return ""
  let mut warnings := ""
  for (key, value) in changes do
    if (Edit.keyError? key).isSome then break
    if value.isEmpty then continue
    -- nopt.clean coerces the validation copy. Persist the raw spelling.
    let parsed ← prepareValue key (.text value)
    let checked := Validation.coerce (kinds.lookup key) key parsed
    if let some reason := invalidReason? loaded.ctx key checked then
      let lines := invalidLines key checked (layer.path.getD "") reason
      warnings := warnings ++ String.join ((lines ++ ["config omitting invalid config values"]).map
        (logLines loaded.config "warn"))
  return warnings

def mutate (loaded : Loaded) (operation : Edit.Operation) : IO Result := do
  let cfg := loaded.config
  let location := Edit.location cfg
  let layer := cfg.atSource location.source
  let messages ← editWarnings loaded layer operation
  let result ← match Edit.edit (Ini.decode (layer.raw.getD "")) operation with
    | .error reason => pure (commandError cfg "" reason)
    | .ok updated =>
      match ← (saveConfig layer location (Ini.encode updated)).toBaseIO with
      | .error err => pure (commandError cfg "" err.toString)
      | .ok () => pure ({} : Result)
  return { result with stderr := messages ++ result.stderr }

def fix (cfg : Layers) : IO Result := do
  let some scope := Auth.scope? (cfg.string "registry") |
    return commandError cfg "ERR_INVALID_URL" "Invalid URL"
  let issues := Auth.problems cfg scope
  if issues.isEmpty then return {}
  let selected := Auth.selected cfg issues
  for change in Auth.repair cfg selected do
    let layer := cfg.atSource change.location.source
    let save := saveConfig layer change.location (Ini.encode change.doc)
    if let .error err ← save.toBaseIO then return commandError cfg "" err.toString
  return .output (Auth.summary selected)

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  let actions := if ["get", "set"].contains doc.name then doc.name :: args else args
  match actions with
  | ["get"] => list loaded false
  | "get" :: keys => get loaded keys
  | "ls" :: _ | "list" :: _ => list loaded true
  | ["set"] | ["delete"] | ["del"] | ["rm"] => return usageError cfg doc
  | "set" :: rest => mutate loaded (.set (Edit.keyValues rest))
  | "delete" :: keys | "del" :: keys | "rm" :: keys => mutate loaded (.delete keys)
  | "fix" :: _ =>
    let (messages, checked) := validateFiles loaded.ctx cfg
    let result ← match checked with
      | .ok valid => fix valid
      | .error err => pure err
    return { result with stderr := messages ++ result.stderr }
  | "edit" :: _ =>
    match ← (openEditor loaded.ctx cfg).toBaseIO with
    | .error err => return commandError cfg "" err.toString
    | .ok 0 => return {}
    | .ok code => return commandError cfg "" s!"editor process exited with code: {code}"
  | _ => return usageError cfg doc

end Vnpm.ConfigCommand
