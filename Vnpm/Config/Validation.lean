import Vnpm.Registry.ReleaseTime
import Vnpm.Config.Display
import Vnpm.SemVer.Version
import Vnpm.Config.Defaults
import Vnpm.Config.Url
import Vnpm.Data.Json
import Vnpm.Config.Ini

namespace Vnpm.Config

/-- Deprecation checks see each expanded name before assignment. Two
    differently spelled keys can produce two warnings for the same option. -/
def Layer.deprecationKeys (layer : Layer) (env : Environment) : List String :=
  match layer.declaredKeys with
  | some names => names.map (interpolate env)
  | none => layer.keys

def deprecationWarnings (layer : Layer) (env : Environment := []) : List String :=
  (layer.deprecationKeys env).filterMap fun key => do
    let text := (← deprecated.lookup key).trimAscii.toString
    let lines := text.splitOn "\n"
    let lines := match lines with
      | first :: second :: rest => first :: second.trimAsciiStart.toString :: rest
      | _ => lines
    return "config " ++ key ++ " " ++ String.intercalate "\n" (lines.mapIdx fun i line =>
      if i == 0 then line else if line.isEmpty then "config" else "config " ++ line)

inductive LoadMessage where
  | warning (text : String)
  | projectPrefix (path : String)
  deriving BEq, Repr, DecidableEq

def Layer.prefixMessage (layer : Layer) : Option LoadMessage := do
  guard layer.declaredPrefix
  return .projectPrefix (← layer.path)

/-- Each load event sees only sources visited so far. The project
    prefix notice is sent after workspace discovery, before #loadObject
    reports deprecations for that project and the remaining files. -/
def loadMessages (cfg : Layers) (env : Environment) (invalid : List String)
    (ignored : Option String) : List LoadMessage :=
  let notes := fun src => deprecationWarnings (cfg.atSource src) env
  let early := notes .builtin ++ invalid ++ notes .cli ++ notes .env ++ ignored.toList
  let late := notes .project ++ notes .user ++ notes .global
  early.map LoadMessage.warning ++ (cfg.atSource .project).prefixMessage.toList ++
    late.map LoadMessage.warning

/-- Preserve the logger arguments. With a single null choice the CLI
    formats the value as "null", whereas JS Array.join leaves it empty. -/
structure ValidationMessage where
  message : String
  description : Value
  deriving Repr, BEq

def ValidationMessage.single (s : String) : ValidationMessage := ⟨"Must be",.text s⟩

def ValidationMessage.choice (s : String) (many := false) : ValidationMessage :=
  ⟨if many then "Must be one or more of:" else "Must be one of:", .text s⟩

def localReason? (ctx : Context) (value : Value) : Option ValidationMessage :=
  let allowed := match value with
    | .null => true
    | .text s => ctx.localAddresses.contains s
    | _ => false
  if allowed then none
  else some (if ctx.localAddresses.isEmpty then ⟨"Must be",.null⟩
    else .choice (String.intercalate ", " ("null" :: ctx.localAddresses)))

/-- Strict literal alternatives in nopt.validate. A list which happens to
    render like an option is still an array. The pinned lockfile format
    definition explicitly accepts both numbers and decimal strings. -/
def enumMember (key : String) (options : List String) : Value → Bool
  | .text s => options.contains s
  | .number n => key == "lockfile-version" && options.contains n.render
  | .null => options.contains "null"
  | _ => false

def invalidReason? (ctx : Context) (key : String) (value : Value) : Option ValidationMessage := Id.run do
  if key == "local-address" then return localReason? ctx value
  let kind := kinds.lookup key
  if value == .emptyList && kind.any Kind.multiple then return none
  if (checkedUrl? key value).isNone then return some (.single "full url with \"http://\"")
  if ["init-version", "init.version"].contains key && (SemVer.valid value.render).isNone then
    return some (.single "full valid SemVer string")
  if let some options := domains.lookup key then
    if !enumMember key options value then
      return some (.choice (String.intercalate ", " options) (kind == some .choices))
  if value == .null && kind.any Kind.nullable then return none
  if key == "before" && ((value matches .invalidDate _) || (Registry.ReleaseTime.millis value.render).isNone) then
    return some (.choice "null, valid Date string")
  if kind == some .number || kind == some .nullableNumber then
    match value with
    | .number _ | .infinity | .negativeInfinity => pure ()
    | _ => return some (if kind == some .nullableNumber then .choice "null, numeric value"
        else .single "numeric value")
  if key == "umask" && !Umask.valid value then
    return some (.single "octal number in range 0o000..0o777 (0..511)")
  if (kind == some .path || kind == some .nullablePath) && !(value matches .text _) then
    return some (.single "valid filesystem path")
  return none

def invalidEvents (key : String) (value : Value) (whereFrom : String) (reason : ValidationMessage) :
    List (List Value) :=
  let quoted := match value with
    | .text s => Json.quote s
    | .invalidDate _ => value.json.render
    | .record .. | .sequence _ | .indexed _ | .infinity | .negativeInfinity => value.json.render
    | _ => value.render
  [[.text "invalid config", .text s!"{key}={quoted}", .text ("set in " ++ whereFrom)],
   [.text "invalid config", .text reason.message, reason.description]]

def renderEvent (event : List Value) := String.intercalate " " (event.map Value.render)

def invalidLines (key : String) (value : Value) (whereFrom : String) (reason : ValidationMessage) :=
  (invalidEvents key value whereFrom reason).map renderEvent

namespace Validation

/-- A higher-priority CLI sibling can shadow an incompatible environment option.
    It does not turn off conflict detection in files. -/
def shadowed (cli : Layer) (key : String) : Bool :=
  ((exclusive.lookup key).getD []).any fun other => (cli.bindings.lookup other).isSome

def visibleEnv (cli env : Layer) : Layer :=
  { env with bindings := env.bindings.filter (fun p => !shadowed cli p.1) }

def conflict (key : String) (previous : List String) : Option String :=
  ((exclusive.lookup key).getD []).find? (previous.contains ·)

def exclusions : List String → List String → Except String Unit
  | _, [] => .ok ()
  | previous, key :: keys =>
    match conflict key previous with
    | some other => .error s!"--{key} cannot be provided when using --{other}"
    | none => exclusions (key :: previous) keys

/-- The raw key selects the list of exclusive siblings. Only successful
    assignments add an expanded name to the set of non-default keys.
    In the environment, only the first conflict decides whether to skip. -/
def namedExclusions (env : Environment) (cli : Option Layer) :
    List String → List String → Except String Unit
  | _, [] => .ok ()
  | previous, key :: keys =>
    match conflict key previous with
    | none => namedExclusions env cli (interpolate env key :: previous) keys
    | some other =>
      if cli.any (fun layer => (layer.bindings.lookup other).isSome) then
        namedExclusions env cli previous keys
      else .error s!"--{key} cannot be provided when using --{other}"

def interpolated (name : String) : Bool := name.contains "${"

/-- Filter environment keys before expansion so an explicit sibling
    cannot remove a distinct assignment introduced through a variable. -/
def inputEnvironment (ctx : Context) (cli : Layer) : Layer :=
  let entries := environmentFields ctx.env
  if entries.any (fun pair => interpolated pair.1) then
    let kept := entries.filter fun pair => !shadowed cli pair.1
    {environmentFrom ctx kept true with declaredKeys := some (entries.map Prod.fst)}
  else visibleEnv cli (environmentLayer ctx)

def previousKeys (cfg : Layers) : List String :=
  [Source.builtin, .cli, .env, .project, .user, .global].flatMap fun s => (cfg.atSource s).keys

/-- Check each new source while the earlier bindings are still intact.
    Files loaded later must not mask an earlier conflict. -/
def loadChecked (env : Environment) (cfg : Layers) (src : Source) (layer : Layer) :
    Except String Layers := do
  let previous := previousKeys cfg
  let names := layer.declaredKeys.getD layer.keys
  if src == .env then
    namedExclusions env (some (cfg.atSource .cli)) previous names
  else if names.any interpolated then
    namedExclusions env none previous names
  else exclusions previous names
  return loadLayer cfg src layer

private def toBoolean (v : Value) : Bool :=
  match v with
  | .text s =>
    if let some n := s.toInt? then n != 0
    else !["", "false", "null"].contains s
  | .flag b => b
  | .number n => n.mantissa != 0
  | .null | .undefined => false
  | _ => true

def coerce (kind : Option Kind) (key : String) (raw : Value) : Value := Id.run do
  -- Only the validation view is trimmed. Unvalidated config and the
  -- document used by config set/delete keep the original array members.
  let v := match raw with
    | .text s => Value.text (JS.trim s)
    | other => other
  if (v == .flag false && key != "proxy" && !(kind.any Kind.boolean) || v == .text "null") &&
      kind.any Kind.nullable then return .null
  if v == .null && kind.any Kind.nullable then return .null
  if key == "proxy" && v == .text "false" then return .flag false
  if key == "replace-registry-host" then return .text v.render
  match kind with
  | some .switch | some .nullableSwitch => return .flag (toBoolean v)
  | some .color => return if v == .text "always" then v else .flag (toBoolean v)
  | some .number | some .nullableNumber =>
    match v with
    | .text s => return (Numeric.parse? s).getD v
    | .flag b => return .number (if b then 1 else 0)
    | .null => return .number 0
    | .sequence _ | .indexed _ =>
      -- nopt's numeric validator calls isNaN and unary plus on the
      -- entire member. Keep its original JSON if conversion fails.
      return (Numeric.parse? v.render).getD v
    | _ => return v
  | some .text | some .nullableText | some .strings | some .nullableStrings => return .text v.render
  | _ => return v

private def browserFlag (v : Value) : Bool := Id.run do
  let .text s := v | return toBoolean v
  if let some (.number n) := Numeric.parse? s then return n.mantissa != 0
  return toBoolean v

def validateBrowser (v : Value) : Value :=
  if v == .null then .null else .flag (browserFlag v)

/-- nopt tests the Boolean alternative before String. Non-CLI values
    retain the original spelling until the command validates config. -/
def browserValue (src : Source) (key : String) (val : Value) : Value :=
  if src == .cli && key == "browser" then validateBrowser val else val

def commandLayer (layer : Layer) : Layer :=
  { layer with bindings := layer.bindings.map fun (k,v) => (k,if k == "browser" then validateBrowser v else v) }

/-- Scalar path arrays reach nopt as raw strings. Resolve each accepted
    string against cwd or home, without a second environment expansion. -/
def checkedField (ctx : Context) (src : Source) (key : String) (value : Value) : Value := Id.run do
  if src == .cli then return field ctx key value
  if !(kinds.lookup key).any (fun k => k == .path || k == .nullablePath) then return value
  let .text s := value | return value
  return .text (if System.Platform.isWindows then WinPath.resolveField ctx.cwd ctx.home ctx.env s
                else Path.resolveField ctx.cwd ctx.home s false)

def check (ctx : Context) (src : Source) (key : String) (v : Value) : Except ValidationMessage Value :=
  let val := browserValue src key (coerce (kinds.lookup key) key v)
  match invalidReason? ctx key val with
  | some reason => .error reason
  | none =>
    let result := (checkedUrl? key val).getD val
    let result := if ["init-version", "init.version"].contains key then
        ((SemVer.valid result.render).map Value.text).getD result else result
    -- Like a URL, umask has a type-specific result before field handling.
    if key == "umask" then .ok ((Umask.validated result).getD result)
    else .ok (checkedField ctx src key result)

/-- nopt keeps insertion order even if a later scalar replaces a previous value. -/
def cliEntries (entries : Bindings) : Bindings :=
  let names := (entries.reverse.map Prod.fst).eraseDups
  let keys := if names.any (fun key => (Json.index? key).isSome) then
      (Json.object (names.map (·, Json.null))).fields.map Prod.fst
    else names
  keys.reverse.flatMap fun key =>
    let group := entries.filter (·.1 == key)
    if (kinds.lookup key).any Kind.multiple then group else group.take 1

def accepted (ctx : Context) (src : Source) (entries : Bindings) : Bindings :=
  entries.filterMap fun (k, v) => (check ctx src k v).toOption.map (k, ·)

/-- An explicitly supplied array shadows inherited values even if nopt
    rejected every element. Insert the marker in the original key order. -/
def fillLists (entries valid : Bindings) : Bindings :=
  let keys := (entries.map Prod.fst).eraseDups
  keys.flatMap fun key =>
    let group := valid.filter (·.1 == key)
    if group.isEmpty && (kinds.lookup key).any Kind.multiple then [(key,.emptyList)]
    else group

def validationEntries (bindings : Bindings) (datesExpanded := false) : Bindings :=
  bindings.flatMap fun (key,v) =>
    if datesExpanded && key == "before" then [(key,v)] else
    match v with
    | .sequence [] => []
    | .sequence xs => xs.reverse.map fun x => (key,Value.ofSlot x)
    | .indexed xs => (Value.presentItems xs).reverse.map (key,·)
    | _ => [(key,v)]

def conversionError := "Cannot convert object to primitive value"

/-- String, numeric, date and URL checks can invoke primitive conversion.
    Config's path validator instead rejects non-strings before calling nopt. -/
def primitiveFailure (key : String) (v : Value) : Bool :=
  v.noPrimitive && (urlKeys.contains key || key == "before" || key == "replace-registry-host" ||
    (kinds.lookup key).any fun k =>
      [.text, .nullableText, .strings, .nullableStrings, .number, .nullableNumber].contains k)

/-- Expand the prepared date slots only for the original, unchanged array.
    Edits may replace the key before validation. Consume this view once. -/
def dateView (layer : Layer) : Layer :=
  match layer.dateItems with
  | none => layer
  | some (original, dates) =>
    let bindings := layer.bindings.flatMap fun (key,v) =>
      if key == "before" && v.slots?.isSome && v == original then dates.reverse.map (key,·)
      else [(key,v)]
    { layer with bindings, dateItems := none }

/-- Keep diagnostics emitted before a conversion fails, in source order. -/
def prepareFile (layer : Layer) (datesExpanded := false) : Layer × Bool :=
  let entries := (validationEntries layer.bindings datesExpanded).reverse
  let checked := entries.takeWhile fun (key,v) => !primitiveFailure key v
  ({ layer with bindings := checked.reverse }, checked.length != entries.length)

/-- The date view has already expanded one level of its original array.
    A nested array is one nopt input, including when its length is zero. -/
def hasDateView (layer : Layer) : Bool :=
  layer.dateItems.any fun (original,_) =>
    original.slots?.isSome && layer.bindings.lookup "before" == some original

def prepareInput (layer : Layer) : Layer × Bool :=
  prepareFile (dateView layer) (hasDateView layer)

/-- nopt checks arrays one item at a time. It reassembles the surviving
    sequence even for a scalar option. For that option an empty sequence
    is deleted, so lookup can fall through to a lower priority source. -/
def validatedArray (key : String) (values : List Value) : Option Value :=
  let items := (values.filter (· != .emptyList)).map Value.slot
  if items.isEmpty && (kinds.lookup key).any (!·.multiple) then none
  else some (.sequence items)

def validatedIndexed (key : String) (values : List Value) : Option Value :=
  if values.any Value.needsIndex then
    some (.indexed ((values.filter (· != .emptyList)).map Value.toItem))
  else validatedArray key values

/-- nopt.clean treats a scalar assigned by config set differently from a
    parsed array. If a list type rejects the scalar, its empty result is
    indexed at zero, leaving an own undefined value for the next check. -/
def validatedGroup (key : String) (original : Option Value) (group : Bindings)
    (editing : Bool) : Bindings :=
  match original with
  | some (.sequence _) | some (.indexed _) =>
    let v := validatedIndexed key (group.reverse.map Prod.snd)
    v.toList.map (key,·)
  | some _ =>
    if editing && group.isEmpty && (kinds.lookup key).any Kind.multiple then
      [(key,.undefined)]
    else group
  | none => group

def restoreArrays (input output : Layer) (editing := false) : Layer := Id.run do
  if !editing && !input.bindings.any (fun p => p.2.slots?.isSome) then return output
  let bindings := input.keys.reverse.flatMap fun key =>
    let group := output.bindings.filter (·.1 == key)
    validatedGroup key (input.bindings.lookup key) group editing
  return {output with bindings}

def cleanEvents (ctx : Context) (src : Source) (layer : Layer) : Layer × List (List Value) :=
  let entries := if src == .cli then cliEntries layer.bindings else layer.bindings
  let label := match src with
    | .cli => "command line options"
    | .env => "environment"
    | _ => layer.path.getD ""
  let warnings := entries.reverse.flatMap fun (k, v) =>
    match check ctx src k v with
    | .error reason => invalidEvents k (coerce (kinds.lookup k) k v) label reason
    | .ok _ => []
  let valid := accepted ctx src entries
  let bindings := if src == .cli then fillLists entries valid else valid
  ({ layer with bindings }, warnings)

def clean (ctx : Context) (src : Source) (layer : Layer) : Layer × List String :=
  let (out,events) := cleanEvents ctx src layer
  (out,events.map renderEvent)

end Validation

end Vnpm.Config
