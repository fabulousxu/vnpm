import Vnpm.Api.Protocol
import Vnpm.Config.Agent

namespace Vnpm.Api.ConfigAgent

open Config

def slug (name : String) := String.ofList (name.toList.map fun c => if c == ' ' then '-' else c)

def vendor (name : String) (github : Bool) (host runner : String) : String :=
  let label := slug name
  let sub := if github then CI.serverName host (JS.trim runner) else ""
  if label.isEmpty then ""
  else "ci/" ++ label ++ if sub.isEmpty then "" else "/" ++ sub

/-- A function or a JS replacement string with dollar expansions must
    retain native String.replace callbacks, coercions and match context. -/
def plain (vars : List (String × String)) : Bool := vars.all fun p => !p.2.contains '$'

def response (template npm : Json) (node os arch ci : String) (workspace : Bool) : Json :=
  let vars := Agent.variables node (npm.string?.getD "") os arch workspace ci
  if let (.str s,.str _) := (template,npm) then
    if plain vars then .str (Agent.render s vars) else .arr [.str ci,.bool workspace]
  else .arr [.str ci,.bool workspace]

def plan : Json → Result
  | .arr [value,npm,.str node,.str os,.str arch,.str name,.bool github,
        .str host,.str runner,.bool project] =>
    if (value == .null || value.string?.isSome) && (npm == .null || npm.string?.isSome) then
      .ok (response value npm node os arch (vendor name github host runner) project)
    else .error invalid
  | _ => .error invalid

end Vnpm.Api.ConfigAgent
