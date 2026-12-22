import Vnpm.Api.Protocol

namespace Vnpm.Api.ArbGather

/-- The host interns objects in first-seen order, starting at 1. A wave
    contains all observations, including repeats and back edges. A gap in
    the assigned IDs would otherwise fabricate a node in the queue. -/
def grow (seen : Nat) : List Nat → Option Nat
  | [] => some seen
  | id :: rest =>
    if 0 < id ∧ id ≤ seen + 1 then grow (max seen id) rest else none

def wave (seen : Nat) (candidates : List Nat) : Option (List Nat) := do
  let stop ← grow seen candidates
  return List.range' (seen + 1) (stop - seen)

abbrev Members := Std.HashSet Nat
abbrev Removal := Nat × Nat

/-- An incoming edge from a node outside the original discovery table
    has source ID zero. Otherwise its source may have left earlier in this
    very pass. The host must present the witnesses in iteration order. -/
def replay (live : Members) : List Removal → Option Members
  | [] => some live
  | (dst,src) :: rest =>
    if live.contains dst && !live.contains src then replay (live.erase dst) rest else none

def increasing (prev : Nat) : List Nat → Bool
  | [] => true
  | id :: rest => prev < id && increasing id rest

/-- Synchronous getters and filters stay on the host. Only the replayed
    live set determines both the next scan and the final ordered result. -/
def prune (order : List Nat) (removed : List Removal) : Option (List Nat) := do
  guard (increasing 0 order && increasing 0 (removed.map Prod.fst))
  let live ← replay (.ofList order) removed
  return order.filter live.contains

def again (order result : List Nat) : Bool :=
  !result.isEmpty && result.length < order.length

def number : Json → Option Nat
  | .num ⟨.ofNat n,0⟩ => if n ≤ 4294967295 then some n else none
  | _ => none

def removal : Json → Option Removal
  | .arr [dst,src] => do return (← number dst, ← number src)
  | _ => none

def indices (items : List Nat) : Json := .arr (items.map fun (n : Nat) => .num n)

def plan : Json → Result
  | .arr [.str "wave",count,.arr entries] => do
    let some seen := number count | throw invalid
    let some rows := entries.mapM number | throw invalid
    let some next := wave seen rows | throw invalid
    return indices next
  | .arr [.str "prune",.arr keys,.arr pairs] => do
    let some order := keys.mapM number | throw invalid
    let some removed := pairs.mapM removal | throw invalid
    let some next := prune order removed | throw invalid
    return .arr [.bool (again order next),indices next]
  | _ => .error invalid

end Vnpm.Api.ArbGather
