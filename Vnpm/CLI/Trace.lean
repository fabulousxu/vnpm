import Vnpm.CLI.Diagnostics
import Vnpm.CLI.NodeSupport
import Vnpm.CLI.Command
import Vnpm.Config.Redact

namespace Vnpm.CLI.Trace

open Config

/-- Logging policy does not determine whether normal startup should
    try to create the selected cache directory. -/
def cachePath? (loaded : Runtime.Loaded) (args : Argv) : Option String :=
  if (setupFailure loaded).isSome || args.isVersion || (misplacedExtension loaded.config).isSome then
    none
  else some (loaded.config.string "cache")

/-- --versions replaces the command and clears usage before dispatch. -/
def requestsUsage (cfg : Layers) (args : Argv) : Bool :=
  cfg.flag "usage" && args.options.lookup "versions" != some (.flag true)

structure Arguments where
  title : String
  words : List String
  deriving Repr, BEq

/-- A value can occur in both remain and cooked, in different positions.
    For credentials suppress both views, even when a value looked like a flag. -/
def secretOptions := ["--otp","--_auth","--_authToken","--_password","--password","--token"]

def sensitive (word : String) : Bool :=
  if secretOptions.contains word then true else
  let lower := word.toLower
  let key := ((lower.dropWhile (· == '-')).toString.splitOn "=").headD ""
  let key := (key.splitOn ":").getLast?.getD ""
  protectedKey key || ["otp","auth","password","passwd","token","secret","keyfile",
    "certfile","private-key","authorization","api-key","bearer"].any (lower.contains ·) ||
    lower.contains "?" || (lower.contains ":" && lower.contains "@") ||
    lower.contains "npm_" || lower.contains "npms_"

def privateCommand (cmd : Option String) : Bool :=
  cmd.any (["login", "logout", "adduser", "profile", "token", "set"].contains ·)

/-- Only schema-defined switches and finite literal domains can be
    included in a config assignment record. No arbitrary string fields. -/
def finiteSetting (key value : String) : Bool :=
  !sensitive key && !sensitive value &&
    (((kinds.lookup key).any Kind.boolean && ["true","false"].contains value) ||
      (domains.lookup key).any (·.contains value))

def settingWord (arg : String) : Bool :=
  match arg.splitOn "=" with
  | [key,value] => finiteSetting key value
  | _ => false

/-- Require the complete cooked vector to be the same closed list of
    assignments. Even one extra or ambiguous word keeps the title hidden. -/
def listedSettings (remain cooked : List String) : Bool :=
  match remain with
  | "config" :: "set" :: args => !args.isEmpty && args.all settingWord && cooked == remain
  | _ => false

def privateArgs (remain cooked : List String) : Bool :=
  let cmd := remain.head?.bind resolve?
  privateCommand cmd || (cmd == some "config" && remain[1]? == some "set" && !listedSettings remain cooked) ||
    remain.any sensitive || cooked.any sensitive

def hidden : Arguments := ⟨"npm ***", ["***"]⟩

def arguments (remain cooked : List String) : Arguments :=
  if privateArgs remain cooked then hidden
  else ⟨(String.intercalate " " ("npm" :: remain.map redact)).trimAscii.toString,
    cooked.map redact⟩

inductive Level where
  | info | verbose | silly | timing | warn | error | http
  deriving BEq, Repr

def Level.name : Level → String
  | .info => "info"
  | .verbose => "verbose"
  | .silly => "silly"
  | .timing => "timing"
  | .warn => "warn"
  | .error => "error"
  | .http => "http"

def visible (mode : String) (timing : Bool) (level : Level) : Bool :=
  mode != "silent" && match level with
    | .timing => timing
    | .error => true
    | .warn => mode != "error"
    | .http => ["http", "info", "verbose", "silly"].contains mode
    | .info => ["info", "verbose", "silly"].contains mode
    | .verbose => mode == "verbose" || mode == "silly"
    | .silly => mode == "silly"

structure Event where
  level : Level
  key : String
  body : String
  numeric : Bool := false
  elapsed : Option Nat := none
  styled : Option String := none

def event (level : Level) (key body : String) (numeric := false) : Event :=
  { level, key, body, numeric }

def settingEvent (entry : String × String) : Option Event :=
  if finiteSetting entry.1 entry.2 then
    some (event .info "config" ("set " ++ Json.quote entry.1 ++ " " ++ Json.quote entry.2))
  else none

/-- npm.load reads force before command validation can coerce the flag. -/
def forceEvent? (cfg : Layers) : Option Event :=
  if cfg.enabled "force" then some (event .warn "using --force" "Recommended protections disabled.")
  else none

def nonAsciiDash (word : String) : Bool :=
  word.front?.any fun c =>
    (0x2010 ≤ c.toNat && c.toNat ≤ 0x2015) || [0x2212, 0xfe58, 0xfe63, 0xff0d].contains c.toNat

/-- lib/cli/entry.js examines npm.argv after shifting the command and
    replacing the original command line for --versions. -/
def dashWords (args : Argv) : List String :=
  if args.isVersion || (args.command.head?.getD "").isEmpty then []
  else args.command.tail.filter nonAsciiDash

def dashMessage := "Argument starts with non-ascii dash, this is probably invalid: "

/-- Never disclose a private invocation through the argument diagnostic. -/
def dashEvent? (args : Argv) (cooked : List String) : Option Event :=
  let words := dashWords args
  if words.isEmpty then none else
  let detail := if privateArgs args.positional cooked then "***"
                else redact (String.intercalate ", " words)
  some (event .error "arg" (dashMessage ++ detail))

def timed (key : String) (start stop : Nat) : Event :=
  let ms := stop - start
  { level := .timing, key, body := s!"Completed in {ms}ms", elapsed := some ms }

/-- npm.js starts a nested timer when entering a subcommand's implementation.
    Its key is the same as the outer timer used when routing the subcommand. -/
def commandName? (args : Argv) (cmd : Option String) : Option String := do
  let name ← cmd
  let doc ← lookupDoc? "" name
  if doc.children.isEmpty then return name
  let child ← lookupDoc? name (← args.command[1]?)
  return child.path.replace " " ":"

def closeCommand (nested : List Event) (name : String) (start stop : Nat) : Event :=
  let key := "command:" ++ name
  if nested.any (fun ev => ev.level == .timing && ev.key == key) then
    event .silly "timing" ("Tried to end timer that doesn't exist: " ++ key)
  else timed key start stop

def Event.decorate (ev : Event) (color : Bool) : String :=
  let style := fun code => paint color code "39" ev.level.name
  match ev.level with
  | .silly => paint color "34" "39" (paint color "2" "22" ev.level.name)
  | .verbose => style "34"
  | .info => style "36"
  | .http => style "32"
  | .timing => style "95"
  | .warn => style "33"
  | .error => style "31"

def format (lead key body : String) : String :=
  let pre := if key.isEmpty then lead else lead ++ " " ++ key
  String.join ((body.splitOn "\n").map fun line =>
    pre ++ (if line.isEmpty then "" else " " ++ line) ++ "\n")

def terminal (cfg : Layers) (ev : Event) : String :=
  if visible (displayLevel cfg) (cfg.flag "timing") ev.level then
    let color := cfg.logColor
    let heading := paint color "1" "22" (cfg.string "heading" "npm")
    let lead := heading ++ " " ++ ev.decorate color
    let body := if color then ev.styled.getD (paint ev.numeric "33" "39" ev.body) else ev.body
    format lead (paint color "94" "39" ev.key) body
  else ""

/-- Preserve the command's own stderr while inserting timer events
    between collected output and final diagnostics. -/
def insertTiming (body : String) (start : Nat) (timing : String) : String :=
  if start == 0 then timing ++ body
  else (body.take start).copy ++ timing ++ (body.drop start).copy

def record (index : Nat) (ev : Event) : String :=
  format (toString index ++ " " ++ ev.level.name) ev.key ev.body

def typeMessage (issue : SetupIssue) : String :=
  s!"TypeError [{issue.code}]: {issue.message}"

/-- Workspace discovery runs after the builtin configuration and before
    the project file. Only discovery sets the workspace default to a path. -/
def workspaceRoot? (cfg : Layers) (root : String) : Option Event := do
  let some (.text _) := cfg.read .defaults "workspace" | none
  let hidden := sensitive root || root.toList.any (fun ch => ch.toNat < 32 || ch.toNat == 127)
  let dest := if hidden then "***" else redact root
  return event .info "config" ("found workspace root at " ++ dest)

def configEvents (cfg : Layers) (root : String) : List Event :=
  let configFile := fun src =>
    let layer := cfg.atSource src
    (layer.path <|> layer.rejectedPath.map Value.render).map fun file =>
      event .silly "config" ("load:file:" ++ file)
  (configFile .builtin).toList ++ (workspaceRoot? cfg root).toList ++
  [Source.project, .user, .global].filterMap configFile

def prelude (cfg : Layers) (node script version root : String) : List Event :=
  [event .verbose "cli" (node ++ " " ++ script),
   event .info "using" ("npm@" ++ cfg.toolVersion), event .info "using" ("node@" ++ version)] ++
  (NodeSupport.warning version).toList.map (event .warn "cli" ·) ++
  configEvents cfg root

def title (args : Arguments) : List Event :=
  [event .verbose "title" args.title,
   event .verbose "argv" (String.intercalate " " (args.words.map Json.quote))]

def conclude (cfg : Layers) (cwd os node : String) (code : UInt32) : List Event :=
  [event .verbose "cwd" cwd, event .verbose "os" os,
   event .verbose "node" node, event .verbose "npm " ("v" ++ cfg.toolVersion),
   event .verbose "exit" (toString code) true,
   if code == 0 then event .info "ok" "" else event .verbose "code" (toString code) true]

def limit? (cfg : Layers) : Option Nat := (LogLimit.read cfg).retained

def file? : Option LogTarget → Option String
  | some (.file name) => some name
  | _ => none

def timingFile (cfg : Layers) (id : String) (args : Arguments) (events : List Event)
    (unfinished : Json.Fields := []) (logfiles : Option (List String) := none)
    (metadata? : Option Json := none) : String :=
  let timers := events.filterMap fun ev => ev.elapsed.map (fun ms => (ev.key, Json.num ms))
  let metadata := Json.obj [("id",.str id), ("command", .arr (args.words.map Json.str)),
    ("logfiles", .arr ((logfiles.getD (file? cfg.logTarget).toList).map Json.str)), ("version", .str cfg.toolVersion)]
  (Json.obj [("metadata",metadata?.getD metadata), ("timers",Json.object timers),
    ("unfinishedTimers",Json.object unfinished)]).render ++ "\n"

/-- Match the full basename, including the historical unnumbered form.
    A .log backup with extra text before or after is not owned by us. -/
def logName (name : String) : Bool :=
  let masked := (name.take 24).toString.map fun c => if c.isDigit then '0' else c
  let rest := (name.drop 24).toString
  masked == "0000-00-00T00_00_00_000Z" && (rest == "-debug.log" ||
    (rest.startsWith "-debug-" && rest.endsWith ".log" && rest.length > 11 &&
      ((rest.drop 7).dropEnd 4).toString.toList.all Char.isDigit))

def candidates (current : Option String) (names : List String) : List String :=
  (names.filter fun name => some name != current && logName name).mergeSort

def retire (current : Option String) (limit : Nat) (names : List String) : List String :=
  let sorted := candidates current names
  sorted.take (sorted.length - limit)

/-- Compute the candidate count before forming the slice. The current
    file and unrelated names never participate in the subtraction. -/
def rotation (limit : LogLimit) (current : Option String) (names : List String) :
    Option (String × List String) := do
  let size := (candidates current names).length
  let (label, n) ← limit.removal size
  return (label, retire current (size - n) names)

/-- The project cannot direct deletion into a new log directory, even
    indirectly via a config file that it selected. -/
def trustedForCleanup (cfg : Layers) : Bool :=
  ["logs-dir", "logs-max", "cache", "userconfig", "globalconfig", "prefix"].all fun key =>
    (cfg.read .project key).isNone

end Vnpm.CLI.Trace
