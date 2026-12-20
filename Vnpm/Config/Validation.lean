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
    return "config " ++ key ++ " " ++ String.intercalate "\nconfig " lines

def invalidReason? (ctx : Context) (key : String) (value : Value) : Option String := Id.run do
  let kind := kinds.lookup key
  if (checkedUrl? key value).isNone then return some "full url with \"http://\""
  if let some options := domains.lookup key then
    if !options.contains value.render then
      let description := if kind == some .choices then "one or more of: " else "one of: "
      return some (description ++ String.intercalate ", " options)
  if value == .null && kind.any Kind.nullable then return none
  if kind == some .number || kind == some .nullableNumber then
    match field ctx key value with
    | .number _ | .infinity => pure ()
    | _ => return some (if kind == some .nullableNumber then "one of: null, numeric value"
        else "numeric value")
  if key == "umask" && !((field ctx key value).render.toNat?.any (· ≤ 511)) then
    return some "octal number in range 0o000..0o777 (0..511)"
  if (kind == some .path || kind == some .nullablePath) && !(value matches .text _) then
    return some "valid filesystem path"
  return none

def invalidLines (key : String) (value : Value) (whereFrom reason : String) : List String :=
  let quoted := match value with
    | .text s => Json.quote s
    | _ => value.render
  [s!"invalid config {key}={quoted} set in {whereFrom}", s!"invalid config Must be {reason}"]

end Vnpm.Config
