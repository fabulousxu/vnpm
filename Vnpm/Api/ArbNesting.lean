import Vnpm.Api.Protocol
import Vnpm.Resolver.Relations

namespace Vnpm.Api.ArbNesting
open Resolver.Nesting

def key : Field → String
  | .project => "isProjectRoot"
  | .parent => "resolveParent"
  | .globalTop => "globalTop"
  | .peer => "peer"

/-- The live JS iterator keeps its own object identities and control
    flow. It evaluates the same ordered predicate as the tree solver. -/
def program : List (String × Bool) :=
  rules.map fun (field, stop) => (key field, stop)

def plan : Json → Result
  | .null => .ok (.arr (program.map fun (k,b) => .arr [.str k,.bool b]))
  | _ => .error invalid

end Vnpm.Api.ArbNesting
