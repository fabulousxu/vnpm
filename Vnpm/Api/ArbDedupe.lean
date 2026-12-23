import Vnpm.Api.ArbDecision
import Vnpm.Install.Command

namespace Vnpm.Api.ArbDedupe
open Install.Command

/-- Keys and their identities stay in the caller. Only the cardinalities
    of the inventory sets cross the boundary, in key iteration order. -/
def cardinality : Json → Option Nat
  | .num ⟨.ofNat n, 0⟩ => some n
  | _ => none

def selection (sizes : List Nat) : Json := .obj [
  ("preferDedupe",.bool true), ("keep",.arr (sizes.map (Json.bool ∘ repeated)))]

def plan : Json → Result
  | .arr raw => do
    let some sizes := raw.mapM cardinality | throw invalid
    return selection sizes
  | _ => .error invalid

end Vnpm.Api.ArbDedupe
