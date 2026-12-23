import Vnpm.Api.ArbDecision

namespace Vnpm.Api.ArbIdealTasks
open ArbDecision

def capacity (parallelism : Nat) := max 1 (parallelism - 1)

def initial (parallelism length : Nat) := min length (capacity parallelism)

def refill : Tree String String :=
  requireAll ["failed","idle"] (.leaf "stop")
    (.ask "pending" (.leaf "run") (.ask "idle" (.leaf "resolve") (.leaf "wait")))

def rules : Json := .obj [("refill",refill.encode id Json.str)]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.num ⟨.ofNat parallelism,0⟩,.num ⟨.ofNat length,0⟩] =>
    .ok (.num (initial parallelism length))
  | _ => .error invalid

end Vnpm.Api.ArbIdealTasks
