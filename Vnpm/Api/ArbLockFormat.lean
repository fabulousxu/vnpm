import Vnpm.Api.ArbLockLoad

namespace Vnpm.Api.ArbLockFormat
open ArbDecision

/-- The host sorts by the current English locale first. Index preserves
    that ordering for all keys absent from the mutable keyOrder array. -/
structure Entry where
  index : Nat
  object : Bool
  rank : Nat
  deriving Repr, DecidableEq

def Entry.priority (e : Entry) : List Nat :=
  [if e.object then 1 else 0,e.rank,e.index]

def before (a b : Entry) := decide (a.priority ≤ b.priority)

def sorted (rows : List Entry) := rows.mergeSort before

def indices (rows : List Entry) := (sorted rows).map Entry.index

def entry (pair : Json × Nat) : Except Error Entry := do
  let (.arr [.bool object,.num rank],index) := pair | throw invalid
  let some value := rank.render.toNat? | throw invalid
  return {index,object,rank := value}

def layout : Tree String String :=
  .ask "infer" (.leaf "infer") (.ask "formatted" (.leaf "explicit") (.leaf "compact"))

def plan : Json → Result
  | .null => .ok (layout.encode id Json.str)
  | .arr rows => do
    let keys ← rows.zipIdx.mapM entry
    return .arr ((indices keys).map fun (i : Nat) => .num i)
  | _ => .error invalid

end Vnpm.Api.ArbLockFormat
