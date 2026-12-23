import Vnpm.Api.ArbDecision
import Vnpm.Resolver.Requirements

namespace Vnpm.Api.ArbIdealChecks
open ArbDecision

/-- Optional branches have their own target platform. A required node
    may be omitted and is always checked against the host otherwise. -/
def required : Tree String Bool :=
  .ask "optional" (.leaf false) (.ask "omit" (.leaf false) (.leaf true))
def active : Tree String Bool :=
  .ask "optional" (.ask "inert" (.leaf false) (.leaf true)) (.leaf false)
def dev := anyOf [["root","devEngines"]]

inductive Response where
  | disable | warn | stop
  deriving DecidableEq, Repr

def Response.name : Response → String
  | .disable => "disable"
  | .warn => "warn"
  | .stop => "stop"

/-- The strict option only controls *required engine* diagnostics.
    Required platform errors propagate directly. -/
def failure : Tree String Response :=
  .ask "internal" (.leaf .stop)
    (.ask "optional" (.leaf .disable)
      (.ask "strict" (.leaf .stop) (.leaf .warn)))

def rules : Json := .obj [
  ("required",required.encode id Json.bool), ("active",active.encode id Json.bool),
  ("dev",dev.encode id Json.bool), ("failure",failure.encode id (Json.str ∘ Response.name))]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbIdealChecks
