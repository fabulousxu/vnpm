import Vnpm.Api.ArbDecision
import Vnpm.Install.BundlePayload

namespace Vnpm.Api.ArbReifyUnpack
open Install ArbDecision

def actions := [Action.change.label,Action.add.label]
def write := anyOf [["change"],["add"]]

/-- A missing entry overrides its bundled marker. Test the latter last
    because inspecting inDepBundle can involve an ancestor traversal. -/
def needed : Tree String Bool :=
  requireAll ["present","child","fresh"] (anyOf [["missing"],["ordinary"]]) (.leaf false)

def rules : Json := .obj [
  ("actions",.arr (actions.map Json.str)), ("write",write.encode id Json.bool),
  ("needed",needed.encode id Json.bool), ("timer",.str "reify:unpack")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbReifyUnpack
