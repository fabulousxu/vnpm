import Vnpm.Registry.ReleaseTime
import Vnpm.Config.Display
import Vnpm.SemVer.Version
import Vnpm.Config.Defaults
import Vnpm.Config.Url
import Vnpm.Data.Json
import Vnpm.Config.Ini

namespace Vnpm.Config

def deprecationWarnings (layer : Layer) : List String :=
  let sectionNames := match layer.raw with
    | some s => if s.contains '[' then (Ini.decode s).sections.map Prod.fst else []
    | none => []
  let keys := ((layer.bindings.reverse.map Prod.fst) ++ sectionNames).eraseDups
  keys.filterMap fun key => do
    let text := (← deprecated.lookup key).trimAscii.toString
    let lines := text.splitOn "\n"
    let lines := match lines with
      | first :: second :: rest => first :: second.trimAsciiStart.toString :: rest
      | _ => lines
    return "config " ++ key ++ " " ++ String.intercalate "\n" (lines.mapIdx fun i line =>
      if i == 0 then line else if line.isEmpty then "config" else "config " ++ line)

private def validUmask : Value → Bool
  | .number n => (toString n).toNat?.any (· ≤ 511)
  | .text s =>
    if s.startsWith "0" then
      let rest := ((s.drop 1).toString.dropPrefix "o").toString
      !rest.isEmpty && rest.toList.all fun c => '0' ≤ c && c ≤ '7'
    else s.toNat?.isSome
  | _ => false

def invalidReason? (ctx : Context) (key : String) (value : Value) : Option String := Id.run do
  let kind := kinds.lookup key
  if value == .emptyList && kind.any Kind.multiple then return none
  if (checkedUrl? key value).isNone then return some "full url with \"http://\""
  if ["init-version", "init.version"].contains key && (SemVer.valid value.render).isNone then
    return some "full valid SemVer string"
  if let some options := domains.lookup key then
    if !options.contains value.render then
      let description := if kind == some .choices then "one or more of: " else "one of: "
      return some (description ++ String.intercalate ", " options)
  if value == .null && kind.any Kind.nullable then return none
  if key == "before" && (Registry.ReleaseTime.millis value.render).isNone then
    return some "one of: null, valid Date string"
  if kind == some .number || kind == some .nullableNumber then
    match field ctx key value with
    | .number _ | .infinity => pure ()
    | _ => return some (if kind == some .nullableNumber then "one of: null, numeric value"
        else "numeric value")
  if key == "umask" && !(validUmask value) then
    return some "octal number in range 0o000..0o777 (0..511)"
  if (kind == some .path || kind == some .nullablePath) && !(value matches .text _) then
    return some "valid filesystem path"
  return none

def invalidLines (key : String) (value : Value) (whereFrom reason : String) : List String :=
  let quoted := match value with
    | .text s => Json.quote s
    | _ => value.render
  [s!"invalid config {key}={quoted} set in {whereFrom}", s!"invalid config Must be {reason}"]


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

def checkSources (cfg : Layers) : Except String Unit :=
  let keys := [Source.builtin, .cli, .env, .project, .user, .global].flatMap fun src =>
    (cfg.atSource src).keys
  exclusions [] keys

private def toBoolean (v : Value) : Bool :=
  match v with
  | .text s =>
    if let some n := s.toInt? then n != 0
    else !["", "false", "null"].contains s
  | .flag b => b
  | .number n => n.mantissa != 0
  | .null => false
  | _ => true

def coerce (kind : Option Kind) (key : String) (v : Value) : Value := Id.run do
  if (v == .flag false && key != "proxy" && !(kind.any Kind.boolean) || v == .text "null") &&
      kind.any Kind.nullable then return .null
  if v == .null && kind.any Kind.nullable then return .null
  if key == "proxy" && v == .text "false" then return .flag false
  match kind with
  | some .switch | some .nullableSwitch => return .flag (toBoolean v)
  | some .color => return if v == .text "always" then v else .flag (toBoolean v)
  | some .number | some .nullableNumber =>
    match v with
    | .flag b => return .number (if b then 1 else 0)
    | .null => return .number 0
    | _ => return v
  | some .text | some .nullableText | some .strings | some .nullableStrings => return .text v.render
  | _ => return v

/-- nopt tries Boolean before String for browser CLI operands.
    Environment and file values retain the configured program name. -/
def browserValue (src : Source) (key : String) (val : Value) : Value :=
  if src == .cli && key == "browser" && val != .null then .flag (toBoolean val) else val

def check (ctx : Context) (src : Source) (key : String) (v : Value) : Except String Value :=
  let val := browserValue src key (coerce (kinds.lookup key) key v)
  match invalidReason? ctx key val with
  | some reason => .error reason
  | none =>
    let result := (checkedUrl? key val).getD val
    let result := if ["init-version", "init.version"].contains key then
        ((SemVer.valid result.render).map Value.text).getD result else result
    .ok (if src == .cli then field ctx key result else result)

/-- nopt keeps insertion order even if a later scalar replaces a previous value. -/
def cliEntries (entries : Bindings) : Bindings :=
  let keys := (entries.reverse.map Prod.fst).eraseDups
  keys.reverse.flatMap fun key =>
    let group := entries.filter (·.1 == key)
    if (kinds.lookup key).any Kind.multiple then group else group.take 1

def accepted (ctx : Context) (src : Source) (entries : Bindings) : Bindings :=
  entries.filterMap fun (k, v) => (check ctx src k v).toOption.map (k, ·)

def clean (ctx : Context) (src : Source) (layer : Layer) : Layer × List String :=
  let entries := if src == .cli then cliEntries layer.bindings else layer.bindings
  let label := match src with
    | .cli => "command line options"
    | .env => "environment"
    | _ => layer.path.getD ""
  let warnings := entries.reverse.flatMap fun (k, v) =>
    match check ctx src k v with
    | .error reason => invalidLines k (coerce (kinds.lookup k) k v) label reason
    | .ok _ => []
  ({ layer with bindings := accepted ctx src entries }, warnings)

end Validation

end Vnpm.Config
