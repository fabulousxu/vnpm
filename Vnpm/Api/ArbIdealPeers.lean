import Vnpm.Api.ArbDecision
import Vnpm.Resolver.Candidate

namespace Vnpm.Api.ArbIdealPeers
open ArbDecision

def ready := anyOf [["valid","present"]]
def pending : Tree String Bool :=
  .ask "peer" (requireAll ["valid","present"] (.leaf false) (.leaf true)) (.leaf false)
def allow := anyOf [["force"],["external","lenient"]]
def skipOptional := anyOf [["missing"],["satisfies"]]
def tolerate := anyOf [["allow"],["optional"],["failed"]]

/-- A recursive resolution can detach the original node. A conflict
    already accounted for as optional is still marked before that check. -/
def after : Tree String String :=
  .ask "valid" (.leaf "next")
    (alternatives [["allow"],["optional"],["failed"]] (.leaf "mark")
      (.ask "attached" (.leaf "fail") (.leaf "stop")))

def rules : Json := .obj [
  ("ready",ready.encode id Json.bool), ("pending",pending.encode id Json.bool),
  ("allow",allow.encode id Json.bool), ("omit",skipOptional.encode id Json.bool),
  ("tolerate",tolerate.encode id Json.bool), ("after",after.encode id Json.str),
  ("code",.str "ERESOLVE"), ("message",.str "unable to resolve dependency tree")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbIdealPeers
