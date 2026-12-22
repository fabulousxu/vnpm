import Vnpm.Api.Protocol
import Vnpm.Resolver.Requirements

namespace Vnpm.Api.ArbOptional
open Resolver.Optional

def table (f : Bool → Bool) : Json :=
  .arr [.bool (f false),.bool (f true)]

/-- Null is an unconditional veto. The host must not call the source
    getter in this branch. -/
def sourceRule (seed : Bool) : Json :=
  if active seed false || active seed true then table (active seed) else .null

def rules : Json :=
  .obj [("ascend",table ascend),("incoming",.arr [sourceRule false, sourceRule true])]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbOptional
