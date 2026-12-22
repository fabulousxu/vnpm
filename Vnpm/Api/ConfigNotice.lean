import Vnpm.Api.Protocol
import Vnpm.Data.Utf16
import Vnpm.CLI.Argv

namespace Vnpm.Api.ConfigNotice

def warnings := ["env","publishConfig"]

def base (key : String) : Option String :=
  if key.contains ':' then (key.splitOn ":").getLast? else none

def known (key : String) (exact matchedBase : Bool) : Bool :=
  exact || ["npm-version","global-prefix","local-prefix"].contains key ||
    ((base key).isSome && matchedBase)

def warning (source key : String) : Option (String × String) := do
  guard (warnings.contains source)
  let short := base key
  let label := short.getD key
  let suffix := if short.isSome then s!" ({key})" else ""
  let change := if source == "env" then "error in a future major version" else
    "stop working in the next major version"
  return (label,s!"Unknown {source} config \"{label}\"{suffix}. This will {change} of npm. " ++
    "See `npm help npmrc` for supported config options.")

def classify (source key : String) (exact matchedBase : Bool) : Json :=
  if known key exact matchedBase then .null
  else .arr [((base key).map Json.str).getD .null,
    ((warning source key).map fun (k,v) => Json.arr [.str k,.str v]).getD .null]

def unknown : Json → Result
  | .arr [.str source,.str key,.bool exact,.bool matchedBase] => .ok (classify source key exact matchedBase)
  | _ => .error invalid

def keyword (single many list : Bool) : String :=
  if single && list then "Must be one or more"
  else if many then if list then "Must be one or more of:" else "Must be one of:"
  else "Must be"

abbrev abbreviate := CLI.Argv.abbreviated

def shorthand (names args : List String) : Option String :=
  names.find? fun k => Utf16.length k > 1 && args.contains ("-" ++ k)

abbrev incorrect := CLI.Argv.incorrect

def problem (message : String) : Error := {code := "EUNKNOWNCONFIG",message}

def flags : Json → Result
  | .arr [.str "abbrev",.str key,.str full] => .error (problem (abbreviate key full))
  | .arr [.str "positional",.str word] => .ok (.arr [.str ("unknown:" ++ word),
      .str (CLI.Argv.positionalNotice word)])
  | .arr [.str "usage",.bool one,.bool many,.bool list] =>
    if one && many then .error invalid else .ok (.str (keyword one many list))
  | .arr [.str "check",.arr names,.arr args] => do
    let some keys := names.mapM Json.string? | throw invalid
    let some inputs := args.mapM Json.string? | throw invalid
    if let some key := shorthand keys inputs then throw (problem (incorrect key))
    return .null
  | .null => .ok (.arr (warnings.map Json.str))
  | _ => .error invalid

end Vnpm.Api.ConfigNotice
