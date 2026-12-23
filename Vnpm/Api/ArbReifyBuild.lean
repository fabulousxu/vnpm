import Vnpm.Api.ArbReifyUnpack
import Vnpm.Install.Rebuild

namespace Vnpm.Api.ArbReifyBuild
open Install ArbDecision

def write := anyOf [["add"],["change"]]

/-- Compute linkedFromRoot before observing isLink, even for an
    unmanaged node. The two equal leaves still represent a getter. -/
def managed : Tree String Bool :=
  alternatives [["direct","active"],["top"]] (anyOf [["link"]])
    (.ask "link" (.leaf false) (.leaf false))

def rules : Json := .obj [
  ("actions",.arr (ArbReifyUnpack.actions.reverse.map Json.str)),
  ("write",write.encode id Json.bool), ("managed",managed.encode id Json.bool),
  ("optional",.bool true), ("timer",.str "reify:build")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbReifyBuild
