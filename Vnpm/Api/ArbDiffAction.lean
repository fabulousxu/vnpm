import Vnpm.Api.ArbDecision
import Vnpm.Install.Identity

namespace Vnpm.Api.ArbDiffAction
open ArbDecision Install

def early : Tree String String :=
  .ask "ideal" (.ask "actual"
    (.ask "roots" (.leaf "")
      (requireAll ["version","patch","kept"] (.leaf "inspect") (.leaf Action.change.label)))
    (.ask "bundled" (.leaf "") (.leaf Action.add.label))) (.leaf Action.remove.label)

/-- Missing executable files force a change even when the digests match.
    A fallback comparison may still observe a malformed integrity value. -/
def stable := anyOf [["unrecorded","bins","resolved"],["matches","bins"]]

def rules : Json := .obj [
  ("early",early.encode id Json.str),
  ("stable",stable.encode id Json.bool), ("change",.str Action.change.label)]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbDiffAction
