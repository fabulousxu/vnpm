import Vnpm.Api.ArbDecision
import Vnpm.Resolver.Ideal

namespace Vnpm.Api.ArbIdealPlacement
open ArbDecision

def broken := anyOf [["invalid","clear"]]
def link := anyOf [["present","link","target"]]

/-- The second membership check is deliberate. save can be an accessor
    on the host, and only an explicit false enables the requested override. -/
def incoming : Tree String String :=
  requireAll ["seen"]
    (alternatives [["saving"],["readOnly","requested"]] (.leaf "retry")
      (.ask "absent" (.leaf "add") (.leaf "keep")))
    (.ask "absent" (.leaf "add") (.leaf "keep"))

def rules : Json := .obj [
  ("broken",broken.encode id Json.bool), ("incoming",incoming.encode id Json.str),
  ("link",link.encode id Json.bool), ("tracker",.str "idealTree"),
  ("conflict",.str "placed with canPlaceSelf=CONFLICT")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbIdealPlacement
