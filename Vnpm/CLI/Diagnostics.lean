import Vnpm.CLI.Branch
import Vnpm.Runtime.Config
import Vnpm.Data.Json
import Vnpm.CLI.Usage
import Vnpm.Config.Auth
import Vnpm.Config.Notice
import Vnpm.Config.LogLimit

namespace Vnpm.CLI

open Vnpm.Config Vnpm.Runtime

/-- display.js indexes LEVEL_OPTIONS with the unvalidated property.
    An array can select a display level without passing the strict
    comparison used for the separate flatOptions.silent flag. -/
def displayLevel (cfg : Layers) : String :=
  let level := cfg.string "loglevel"
  if level == "" then ((cfg.get "loglevel").map Value.render).getD "" else level

/-- Format each line individually, preserving blank lines in multi-line usage errors. -/
def logLines (cfg : Layers) (level text : String) : String := Id.run do
  if (cfg.get "heading").any Value.noPrimitive then return ""
  let filter := displayLevel cfg
  if filter == "silent" || (filter == "error" && level == "warn") then return ""
  let color := cfg.logColor
  let label := paint color "1" "22" (cfg.string "heading" "npm")
  let level := paint color (if level == "error" then "31" else "33") "39" level
  let lead := (if label.isEmpty then "" else label ++ " ") ++ level
  return String.join ((text.splitOn "\n").map fun s =>
    lead ++ (if s.isEmpty then "" else " " ++ s) ++ "\n")

def jsonError (code summary : String) (detail : String := "") : String :=
  let fields : Json.Fields := if code.isEmpty then [] else [("code", .str code)]
  let fields := Json.put "summary" (.str summary.trimAscii.toString) fields
  let fields := Json.put "detail" (.str detail) fields
  (Json.obj [("error", .obj fields)]).render "  " ++ "\n"

def exitMessage (cfg : Layers) : String :=
  match cfg.logTarget with
  | some (.file path) => "A complete log of this run can be found in: " ++ path
  | some (.failed dir) =>
    "Log files were not written due to an error writing to the directory: " ++ dir ++
      "\nYou can rerun the command with `--loglevel=verbose` to see the logs in your terminal"
  | none =>
    let limit := ((cfg.get "logs-max").map Value.render).getD "10"
    if (LogLimit.read cfg).nonpositive then
      "Log files were not written due to the config logs-max=" ++ limit
    else ""

def exitLog (cfg : Layers) : String :=
  let message := exitMessage cfg
  if message.isEmpty then "" else logLines cfg "error" message

def commandError (cfg : Layers) (code summary : String) : Result :=
  let key := paint cfg.logColor "94" "39" "code"
  let codeLine := if code.isEmpty then "" else logLines cfg "error" (key ++ " " ++ code)
  { stdout := if cfg.flag "json" then jsonError code summary else ""
    stderr := codeLine ++ logLines cfg "error" summary ++ exitLog cfg
    exitCode := 1, errorCode := code, errorUsage := if code == "EUSAGE" then some summary else none }

def editorResult (cfg : Layers) (code : UInt32) : Result :=
  let result := if code == 0 then ({} : Result)
    else commandError cfg "" s!"editor process exited with code: {code}"
  {result with resumeProgress := true}

def defaultUnicode (cfg : Layers) := cfg.read .defaults "unicode" == some (.flag true)

def usageError (cfg : Layers) (doc : CommandDoc) (parent reason : String := "") : Result :=
  let intro := if reason.isEmpty then "" else reason ++ "\n\n"
  commandError cfg "EUSAGE" ("\n" ++ intro ++ Usage.command doc parent (unicode := defaultUnicode cfg))

/-- setEnvs writes these effective values to process.env before the
    display asks for flatOptions. Values overridden by later layers no
    longer participate in this group of assignments. -/
def exportFailure (cfg : Layers) : Bool :=
  ["editor", "node-options", "node-gyp"].any fun key => (cfg.get key).any Value.noPrimitive

def exportIssue (cfg : Layers) : Option SetupIssue :=
  if let some why := dynamicFailure cfg then some why
  else if (cfg.get "prefix").any Value.noPrimitive || exportFailure cfg then
    some (.plain Validation.conversionError)
  else none

/-- Empty and falsy values select the cache default. A truthy non-path
    reaches path.resolve after cache setup, before any command runs. -/
def invalidLogs? (cfg : Layers) : Option Value := do
  let value ← cfg.get "logs-dir"
  guard (value.truthy && !(value matches .text _))
  return value

def displayFailure (cfg : Layers) : Option SetupIssue := do
  let level ← cfg.get "loglevel"
  if level.noPrimitive then return .plain Validation.conversionError
  guard (!((domains.lookup "loglevel").getD []).contains level.render)
  return .plain "Cannot read properties of undefined (reading 'index')"

/-- The display reads flatOptions before npm creates any cache, log
    or timing directories, including for a plain version request. -/
def setupFailure (loaded : Loaded) : Option SetupIssue :=
  if let some why := exportIssue loaded.exportConfig then some why
  else match loaded.config.flattenFailure with
    | some msg => some ⟨msg,loaded.config.flattenCode⟩
    | none => displayFailure loaded.config

theorem setupFailure_flatten (loaded : Loaded) (msg : String)
    (failed : loaded.config.flattenFailure = some msg) : (setupFailure loaded).isSome = true := by
  unfold setupFailure
  rw [failed]
  split <;> rfl

def misplacedExtension (cfg : Layers) : Option Source := do
  let (source,value) ← cfg.find "extension-file"
  guard (value != .null && ![Source.cli,.project,.defaults].contains source)
  return source

private def known (key : String) : Bool := Id.run do
  if (kinds.lookup key).isSome || ["npm-version", "global-prefix", "local-prefix"].contains key then
    return true
  if key.contains ':' then
    let last := (key.splitOn ":").getLast?.getD ""
    return (kinds.lookup last).isSome || ["_auth", "_authToken", "_password", "certfile",
      "email", "keyfile", "username"].contains last
  return false

def unknown (cfg : Layers) (source : Source) : List String :=
  let layer := cfg.atSource source
  (layer.declaredKeys.getD layer.keys).filter (!known ·)

private def displayKey (key : String) (flag : Bool := false) : String :=
  let last := (key.splitOn ":").getLast?.getD key
  let name := if last.isEmpty then key else last
  (if flag then "--" ++ name else "\"" ++ name ++ "\"") ++
    (if name == key then "" else s!" ({key})")

def warnText (cfg : Layers) (text : String) : String :=
  logLines cfg "warn" (paint cfg.logColor "94" "39" text)

def publishUnknown (cfg : Layers) (key : String) : String :=
  if known key then "" else
  warnText cfg (Notice.message "publishConfig" key).2

/-- Node colors the title separately on every line, including empty
    continuation lines of a multi-line deprecation warning. -/
def configTitle (color : Bool) (line : String) : String :=
  let title := if line.startsWith "invalid config " then "invalid config" else "config"
  if line == title || line.startsWith (title ++ " ") then
    paint color "94" "39" title ++ (line.drop title.length).toString
  else line

private def configWarning (cfg : Layers) (text : String) : String :=
  logLines cfg "warn" (String.intercalate "\n" ((text.splitOn "\n").map (configTitle cfg.logColor)))

def renderLoadMessage (cfg : Layers) : LoadMessage → String
  | .warning text => configWarning cfg text
  | .projectPrefix path =>
    let label := paint cfg.logColor "94" "39" "config"
    logLines cfg "error" s!"{label} prefix cannot be changed from project config: {path}."

def configMessages (loaded : Loaded) : String :=
  String.join (loaded.warnings.map (renderLoadMessage loaded.config))

def optionMessages (cfg : Layers) (args : Argv) : String := Id.run do
  let mut out := String.join (args.warnings.map (configWarning cfg))
  for key in unknown cfg .env do
    out := out ++ warnText cfg (Notice.message "env" key).2
  return out

def unknownConfigs (cfg : Layers) (allowed : List String := []) : String × Option Result := Id.run do
  let flags := (unknown cfg .cli).filter (!allowed.contains ·)
  let mut messages := ""
  let mut sections := []
  if !flags.isEmpty then
    let lines := flags.map fun key => "  - " ++ displayKey key true
    let plural := if flags.length == 1 then "" else "s"
    sections := [String.intercalate "\n" ([s!"Unknown cli flag{plural}:"] ++ lines ++
      ["Run `npm help config` for supported options."])]
  let mut errors := []
  for src in [Source.builtin, .project, .user, .global] do
    for key in unknown cfg src do
      let label := s!"{src.label} config {displayKey key}"
      if cfg.flag "strict-npmrc" then
        errors := s!"  - {label} from {(cfg.atSource src).path.getD ""}" :: errors
      else
        messages := messages ++ warnText cfg (s!"Unknown {label}. " ++
          "This will stop working in the next major version of npm. " ++
          "See `npm help npmrc` for supported config options.")
  if !errors.isEmpty then
    let plural := if errors.length == 1 then "" else "s"
    sections := sections ++ [String.intercalate "\n" ([s!"Unknown npm configuration key{plural}:"]
      ++ errors.reverse ++ ["See `npm help npmrc` for supported config options."])]
  return (messages, if sections.isEmpty then none else
    some (commandError cfg "EUNKNOWNCONFIG" (String.intercalate "\n\n" sections)))

/-- Construct the registry scope even when an unvalidated higher layer
    supplies the value. URL reads array values through their string form. -/
def registryScope (cfg : Layers) : Except Result String := do
  let some registry := cfg.get "registry" |
    throw (commandError cfg "ERR_INVALID_URL" "Invalid URL")
  if registry.noPrimitive then throw (commandError cfg "" Validation.conversionError)
  let some scope := Auth.scope? registry.render |
    throw (commandError cfg "ERR_INVALID_URL" "Invalid URL")
  return scope

/-- Validate in load order. npm constructs a registry scope after each file,
    before cleaning higher-priority sources. Keep all intervening diagnostics. -/
def validateFiles (ctx : Context) (cfg : Layers) : String × Except Result Layers := Id.run do
  let mut cfg := cfg
  let mut messages := ""
  for src in [Source.global, .user, .project, .env] do
    let input := cfg.atSource src
    let (ready, failed) := Validation.prepareInput input
    let (layer, lines) := Validation.clean ctx src ready
    messages := messages ++ String.join (lines.map (configWarning cfg))
    if failed then return (messages, .error (commandError cfg "" Validation.conversionError))
    cfg := cfg.set src (Validation.restoreArrays input (Validation.commandLayer layer))
    if src != .env then
      if let .error err := registryScope cfg then return (messages, .error err)
  return (messages, .ok cfg)

/-- The config command can inspect a broken configuration. Legacy commands
    such as get validate file and environment values before dispatching. -/
def validateCommand (loaded : Loaded) (doc : CommandDoc) : String × Except Result Layers := Id.run do
  if doc.skipConfigValidation then return ("", .ok loaded.config)
  let (messages, result) := validateFiles loaded.ctx loaded.config
  let .ok cfg := result | return (messages, result)
  let scope ← match registryScope cfg with
    | .ok name => pure name
    | .error err => return (messages, .error err)
  let issues := Auth.problems cfg scope
  if !issues.isEmpty then
    return (messages, .error (commandError cfg "ERR_INVALID_AUTH" (Auth.invalidMessage issues)))
  return (messages, .ok cfg)

/-- In base-cmd the length read is guarded by a strict false check.
    Later npm#exec can short-circuit it on a truthy workspaces value. -/
def filterError? (cfg : Layers) : Option Result := do
  let v ← cfg.get "workspace"
  guard (v == .null || v == .undefined)
  return commandError cfg "" s!"Cannot read properties of {v.render} (reading 'length')"

def workspaceConflict? (cfg : Layers) : Option Result := Id.run do
  if cfg.get "workspaces" == some (.flag false) then
    if let some err := filterError? cfg then return some err
    if Workspaces.hasFilters cfg then
      return some (commandError cfg "" "Cannot use --no-workspaces and --workspace at the same time")
  return none

def workspaceError? (cfg : Layers) (supported ignoreImplicit : Bool) : Option Result := Id.run do
  if !cfg.flag "workspaces" then
    if let some err := filterError? cfg then return some err
  if Workspaces.requested cfg ignoreImplicit then
    if cfg.isGlobal then return some (commandError cfg "" "Workspaces not supported for global packages")
    if !supported then
      return some (commandError cfg "ENOWORKSPACES" "This command does not support workspaces.")
  return none

end Vnpm.CLI
