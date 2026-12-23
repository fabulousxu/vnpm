import Vnpm.Api.ArbDecision
import Vnpm.Api.ArbGather
import Vnpm.Resolver.WorkspaceLog

namespace Vnpm.Api.ArbWorkspaceSet
open ArbDecision Resolver.WorkspaceLog

def direct := anyOf [["external","target"]]
def eligible := anyOf [["target","ordinary"]]
def incoming := anyOf [["root"],["selected"]]

def rules : Json := .obj [
  ("direct",direct.encode id Json.bool), ("eligible",eligible.encode id Json.bool),
  ("incoming",incoming.encode id Json.bool), ("section",.str category), ("empty",.str empty)]

/-- Extras in the last wave enter the result without being traversed.
    Keep previously discovered IDs in place and append each fresh ID once. -/
def finish (seen extras : List Nat) : Option (List Nat) := do
  guard (seen == List.range' 1 seen.length)
  let last ← ArbGather.wave seen.length extras
  return seen ++ last

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "absent",.str name] => .ok (.str (absent name))
  | .arr [.str "missing",.str name] => .ok (.str (missing name))
  | .arr [.str "finish",.arr order,.arr values] => do
    let some seen := order.mapM ArbGather.number | throw invalid
    let some extras := values.mapM ArbGather.number | throw invalid
    let some result := finish seen extras | throw invalid
    return ArbGather.indices result
  | _ => .error invalid

end Vnpm.Api.ArbWorkspaceSet
