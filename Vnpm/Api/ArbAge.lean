import Vnpm.Api.Protocol
import Vnpm.Registry.ReleasePolicy
import Vnpm.Data.Utf16

namespace Vnpm.Api.ArbAge
open Registry.ReleasePolicy

def maxPattern := Registry.Exclusion.maxPattern

def typeError (message : String) : Error := { name := "TypeError", message }

def route (alias registry : Bool) : List String :=
  (if alias && registry then ["subSpec"] else []) ++ ["name"]

/-- One call per visited pattern, so invalid and getter-backed elements
    after the first match are never evaluated. null denotes a non-string
    in a slot that has already passed the host identity/absence checks. -/
def check (name : Json) (pattern : String) : Result :=
  if Utf16.length pattern > maxPattern then .error (typeError "pattern is too long")
  else match name with
  | .str value => .ok (.bool (exempt value [pattern]))
  | .null => if pattern.isEmpty then .ok (.bool false) else .error (typeError "p.split is not a function")
  | _ => .error invalid

def plan : Json → Result
  | .arr [.str "route",.bool alias,.bool registry] =>
    .ok (.arr ((route alias registry).map Json.str))
  | .arr [.str "check",name,.str pattern] => check name pattern
  | .arr [.str "check",_,.null] => .error (typeError "invalid pattern")
  | _ => .error invalid

end Vnpm.Api.ArbAge
