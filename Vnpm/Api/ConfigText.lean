import Vnpm.Api.Protocol
import Vnpm.Lifecycle.Policy
import Vnpm.Config.Input

namespace Vnpm.Api.ConfigText

open Config.Interpolation

/-- Transfer only the syntax of the input. The caller retains its environment,
    including accessors, duplicate reads, and values that are not strings. -/
def encode : Part → Json
  | .text s => .str s
  | .field key fallback escaped =>
    .arr [.str key,.str fallback,(escaped.map Json.str).getD .null]

def syntaxOf (s : String) : Json := .arr ((split s).toList.map encode)

def replacements : Json → Result
  | .str value => .ok (syntaxOf value)
  | _ => .error invalid

def scripts : Json → Result
  | .arr rows => do
    let some entries := rows.mapM Json.string? | throw invalid
    return .arr ((Lifecycle.Policy.parseList entries).map Json.str)
  | _ => .error invalid

end Vnpm.Api.ConfigText
