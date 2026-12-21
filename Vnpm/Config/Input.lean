import Lean.Data.Json
import Vnpm.Config.Paths

namespace Vnpm.Config

abbrev Environment := List (String × String)

structure Context where
  cwd : String
  home : String
  appRoot : String
  nodeExe : String
  env : Environment
  localAddresses : List String := []
  deriving Inhabited

def Context.defaultPrefix (ctx : Context) : String :=
  let base := Path.parent (Path.parent ctx.nodeExe)
  match ctx.env.lookup "PREFIX" with
  | some dir => if dir.isEmpty then base else dir
  | none => match ctx.env.lookup "DESTDIR" with
    | some dest => Path.absolute "/" (dest ++ "/" ++ base)
    | none => base

/-- Split raw segments before interpolation. A substituted backslash cannot escape
    the next placeholder and interpolated values are never evaluated recursively. -/
def interpolate (env : Environment) (value : String) : String := Id.run do
  let first :: parts := value.splitOn "${" | return value
  let mut out := ""
  let mut before := first
  for part in parts do
    let fields := part.splitOn "}"
    let token := fields.headD ""
    let optional := token.endsWith "?"
    let name := if optional then (token.dropEnd 1).toString else token
    if fields.length < 2 || name.isEmpty || name.toList.any ("${?}".toList.contains ·) then
      out := out ++ before ++ "${"
      before := part
    else
      let slashes := (before.toList.reverse.takeWhile (· == '\\')).length
      out := out ++ (before.dropEnd ((slashes + 1) / 2)).toString
      let literal := "${" ++ token ++ "}"
      out := out ++ (if slashes % 2 == 1 then literal
        else (env.lookup name).getD (if optional then "" else literal))
      before := String.intercalate "}" fields.tail
  return out ++ before

def envKey? (raw : String) : Option String := do
  guard (raw.toLower.startsWith "npm_config_")
  let key := (raw.drop 11).toString
  if key.startsWith "//" then return key
  return ((key.take 1).toString ++ (key.drop 1).toString.replace "_" "-").toLower

def field (ctx : Context) (key : String) (raw : Value) : Value := Id.run do
  let .text input := raw | return raw
  let value := input.trimAscii.toString
  let kind := kinds.lookup key
  if kind.any Kind.boolean && kind != some .browser && value.isEmpty then return .flag true
  if key != "replace-registry-host" && !(kind.any fun k => [.text, .nullableText, .path, .nullablePath, .strings,
      .nullableStrings, .number, .nullableNumber, .browser].contains k) then
    match value with
    | "true" => return .flag true
    | "false" => return .flag false
    | "null" => return .null
    | _ => pure ()
  let expanded := interpolate ctx.env value
  if kind == some .path || kind == some .nullablePath then
    return .text (Path.resolveHome ctx.cwd ctx.home expanded)
  if kind == some .number || kind == some .nullableNumber then
    if expanded.isEmpty then return .number 0
    if let some n := expanded.toInt? then return .number (.fromInt n)
    if let .ok (.num n) := Lean.Json.parse expanded then return .number n
  if key == "umask" then
    let digits := ((expanded.dropPrefix "0").toString.dropPrefix "o").toString
    if expanded.startsWith "0" && !digits.isEmpty && digits.toList.all (fun c => '0' ≤ c && c ≤ '7') then
      let n : Nat := digits.toList.foldl (fun total c => 8 * total + c.toNat - 48) 0
      return .number (.fromInt n)
    if let some n := expanded.toNat? then return .number (.fromInt n)
  return .text expanded

def fromEnvironment (ctx : Context) : Bindings := Id.run do
  let mut entries : Bindings := []
  for (raw, value) in ctx.env do
    if value.isEmpty then continue
    let some key := envKey? raw | continue
    let key := interpolate ctx.env key
    entries := entries.filter (·.1 != key)
    let values := if (kinds.lookup key).any Kind.multiple then value.splitOn "\n\n" else [value]
    for v in values do
      entries := (key, field ctx key (.text v)) :: entries
  return entries

namespace Ini

private def unescape (s : String) : String := Id.run do
  let mut out := ""
  let mut escaped := false
  for c in s.toList do
    if escaped then
      if !"\\#;".toList.contains c then out := out.push '\\'
      out := out.push c
      escaped := false
    else if c == '\\' then escaped := true
    else if c == '#' || c == ';' then break
    else out := out.push c
  if escaped then out := out.push '\\'
  return out.trimAscii.toString

def unquote (value : String) : String :=
  let text := value.trimAscii.toString
  if text.startsWith "\"" && text.endsWith "\"" then
    match Lean.Json.parse text with
    | .ok (.str s) => s
    | _ => text
  else if text.startsWith "'" && text.endsWith "'" then
    ((text.drop 1).dropEnd 1).toString
  else unescape text

/-- npmrc has flat, repeatable key[] bindings. A section must never introduce
    its keys into the top-level configuration. -/
def parse (input : String) : Bindings := Id.run do
  let mut entries : Bindings := []
  let mut arrays : List String := []
  for raw in (input.replace "\r" "\n").splitOn "\n" do
    let line := raw.trimAscii.toString
    if line.isEmpty || line.startsWith "#" || line.startsWith ";" then continue
    if raw.startsWith "[" && line.endsWith "]" then break
    let name :: parts := line.splitOn "=" | continue
    let key := unquote name
    let array := key.endsWith "[]" && key.length > 2
    let key := if array then (key.dropEnd 2).toString else key
    if key.isEmpty || key == "__proto__" then continue
    if array then arrays := key :: arrays
    let value := if parts.isEmpty then "true" else unquote (String.intercalate "=" parts)
    let scalar := match value with
      | "true" => Value.flag true
      | "false" => Value.flag false
      | "null" => Value.null
      | s => Value.text s
    if !arrays.contains key then entries := entries.filter (·.1 != key)
    entries := (key, scalar) :: entries
  return entries

end Ini

def parseFile (ctx : Context) (input : String) : Bindings :=
  (Ini.parse input).map fun (raw, value) =>
    let key := interpolate ctx.env raw
    (key, field ctx key value)

end Vnpm.Config
