import Vnpm.Config.Schema
import Vnpm.CLI.Result

namespace Vnpm.Config

inductive Source where
  | defaults | builtin | global | user | project | env | cli
  deriving Repr, BEq, DecidableEq, Inhabited

def Source.label : Source → String
  | .defaults => "default"
  | .builtin => "builtin"
  | .global => "global"
  | .user => "user"
  | .project => "project"
  | .env => "env"
  | .cli => "cli"

/-- Lookup order is independent of the order in which the files were discovered. -/
def priority : List Source := [.cli, .env, .project, .user, .global, .builtin, .defaults]

/-- A load error can be reported as JSON before the logger is available. -/
structure SetupIssue where
  message : String
  code : String := ""
  deriving Repr, DecidableEq

/-- Node propagates the negative file errno through the process status. -/
def SetupIssue.exitCode (issue : SetupIssue) : UInt32 :=
  match issue.code with
  | "EACCES" => 243
  | "ENOTDIR" => 236
  | "EISDIR" => 235
  | "ENAMETOOLONG" => 220
  | "ELOOP" => 216
  | _ => 1

structure Layer where
  bindings : Bindings := []
  path : Option String := none
  /-- Remember the rejected readFile argument for duplicate-source and save diagnostics. -/
  rejectedPath : Option Value := none
  raw : Option String := none
  /-- Keys as checked for unknown options, before name interpolation. -/
  declaredKeys : Option (List String) := none
  /-- Truthiness of the literal prefix key before name and value expansion. -/
  declaredPrefix : Bool := false
  /-- An interpolated CLI name can assign a non-string scalar to a list option. -/
  scalarLists : List String := []
  pendingScope : Option String := none
  /-- Observed before flattening. Only the source owning the key can raise it. -/
  caFileIssue : Option SetupIssue := none
  /-- Dynamic defaults already replaced by an explicit binding, including null. -/
  fixedPaths : List String := []
  /-- The raw array remains observable until a command validates the layer.
      Date values depend on the host timezone, resolved once at load. -/
  dateItems : Option (Value × List Value) := none

def Layer.scalarList (layer : Layer) (src : Source) (key : String) : Bool :=
  src == .cli && layer.scalarLists.contains key

/-- This is the result of opening a file, never a config binding. -/
inductive LogTarget where
  | file (path : String)
  | failed (dir : String)
  deriving Repr, BEq

/-- The display tests the two output streams independently. -/
structure OutputStreams where
  stdoutTTY : Bool := false
  stderrTTY : Bool := false
  term : Option String := none
  deriving Repr, BEq, Inhabited

def OutputStreams.progressCapable (s : OutputStreams) : Bool :=
  s.stdoutTTY && s.stderrTTY && s.term != some "dumb"

def OutputStreams.progressDefault (s : OutputStreams) (ci : Bool) : Bool :=
  !ci && s.progressCapable

def colorFor (option : Option Value) (tty : Bool) : Bool :=
  option == some (.text "always") || (option.any Value.truthy && tty)

def SetupIssue.plain (message : String) : SetupIssue := {message}

def Value.received : Value → String
  | .sequence _ | .indexed _ | .emptyList => "an instance of Array"
  | .record true _ => "[Object: null prototype]"
  | .record false _ => "an instance of Object"
  | .flag b => s!"type boolean ({b})"
  | .number n => s!"type number ({n})"
  | .null => "null"
  | .undefined => "undefined"
  | other => other.render

def SetupIssue.pathType (name : String) (v : Value) (file := false) : SetupIssue :=
  let path := if file then "string or an instance of Buffer or URL" else "string"
  ⟨s!"The \"{name}\" argument must be of type {path}. Received {v.received}", "ERR_INVALID_ARG_TYPE"⟩

structure Layers where
  atSource : Source → Layer := fun _ => {}
  logTarget : Option LogTarget := none
  /-- Timing and error reports use this same id, even when debug logs are disabled. -/
  traceId : Option String := none
  streams : OutputStreams := {}
  flattenFailure : Option String := none
  flattenCode : String := ""
  /-- Once a source omits dev, later sources do not undo NODE_ENV. -/
  productionEnv : Bool := false
  /-- A truthy ignore-scripts in Config.flat can suppress library hooks
      even if BaseCommand subsequently validated the value as false. -/
  flatIgnoreScripts : Bool := false
  flatStrictScripts : Bool := false
  flatForegroundScripts : Bool := false

namespace Layers

def set (config : Layers) (source : Source) (layer : Layer) : Layers :=
  { config with atSource := fun s => if s = source then layer else config.atSource s }

def read (config : Layers) (source : Source) (key : String) : Option Value :=
  (config.atSource source).bindings.lookup key

/-- Only the installed tool may choose the version reported by its CLI.
    User and project bindings remain visible through ordinary config queries. -/
def toolVersion (config : Layers) : String :=
  match config.read .defaults "npm-version" with
  | some (.text v) => v
  | _ => CLI.npmVersion

def selectFrom (config : Layers) (key : String) : List Source → Option (Source × Value)
  | [] => none
  | source :: lower =>
    match config.read source key with
    | some value => some (source, value)
    | none => selectFrom config key lower

def find (config : Layers) (key : String) : Option (Source × Value) :=
  config.selectFrom key priority

def get (config : Layers) (key : String) : Option Value :=
  (config.find key).map Prod.snd

def enabled (config : Layers) (key : String) : Bool :=
  (config.get key).any Value.truthy

/-- npm tests these routing and display switches directly, including
    unvalidated config commands. Other flags still require Boolean true. -/
def flag (config : Layers) (key : String) : Bool :=
  if key == "timing" || key == "usage" || key == "workspaces" then config.enabled key
  else config.get key == some (.flag true)

/-- link and find-dupes set another option before creating Arborist.
    Config.set invalidates the flat cache and forces a validated read. -/
def scriptOptions (cfg snapshot : Layers) (command : String) : Layers :=
  let cached := command != "link" && command != "find-dupes"
  {cfg with
    flatIgnoreScripts := cached && snapshot.enabled "ignore-scripts"
    flatStrictScripts := cached && snapshot.enabled "strict-allow-scripts"
    -- npm pack explicitly passes the checked setting or its own default.
    flatForegroundScripts := cached && command != "pack" && snapshot.enabled "foreground-scripts"}

/-- Both decisions can suppress a hook. A cached value never grants permission. -/
def ignorePackageScripts (cfg : Layers) : Bool :=
  cfg.flag "ignore-scripts" || cfg.flatIgnoreScripts

/-- Strict preflight and Arborist both consult flatOptions. These switches
    do not change the project grants, the bypass, or the root hooks. -/
def strictScriptReview (cfg : Layers) : Bool :=
  cfg.flag "strict-allow-scripts" || cfg.flatStrictScripts

def foregroundPackageScripts (cfg : Layers) : Bool :=
  cfg.flag "foreground-scripts" || cfg.flatForegroundScripts

def string (config : Layers) (key : String) (fallback : String := "") : String :=
  match config.get key with
  | some (.text s) => s
  | some (.number n) => toString n
  | _ => fallback

def values (config : Layers) (key : String) : List Value :=
  match config.find key with
  | none => []
  | some (source, _) =>
    ((config.atSource source).bindings.filterMap fun (k, v) =>
      if k == key then some v else none).reverse.flatMap Value.values

def stdoutColor (cfg : Layers) : Bool := colorFor (cfg.get "color") cfg.streams.stdoutTTY

def logColor (cfg : Layers) : Bool := colorFor (cfg.get "color") cfg.streams.stderrTTY

def showProgress (cfg : Layers) : Bool :=
  cfg.streams.progressCapable && (cfg.get "progress").any Value.truthy &&
    cfg.string "loglevel" != "silent"

def isGlobal (config : Layers) : Bool :=
  config.enabled "global" || config.string "location" == "global"

end Layers

end Vnpm.Config
