import Vnpm.Api.ArbDecision

namespace Vnpm.Api.ArbNodeBundle
open ArbDecision

/-- The host inserts the receiver into the shared traversal when
    acquiring its parent. Incoming edges use the same traversal state. -/
def search : Tree String String :=
  .ask "seen" (.leaf "none") (.ask "visit" (.ask "inherited" (.leaf "ancestor")
    (.ask "explicit" (.leaf "parent") (.leaf "incoming"))) (.leaf "none"))

def matchParent := anyOf [["found","parent"]]
def dependency := anyOf [["found","other"]]

def rules : Json := .obj [
  ("search",search.encode id Json.str), ("matches",matchParent.encode id Json.bool),
  ("dependency",dependency.encode id Json.bool)]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbNodeBundle
