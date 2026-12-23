import Vnpm.Api.ArbIdealTasks
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealTasks
open ArbDecision

theorem initial_bounds (cores size : Nat) :
    initial cores size ≤ size ∧ initial cores size ≤ capacity cores ∧
    (initial cores size = 0 ↔ size = 0) := by
  unfold initial capacity
  omega

theorem single_slot (cores size : Nat) (small : cores ≤ 2) (work : 0 < size) :
    initial cores size = 1 := by unfold initial capacity; omega

theorem reserves_core (cores size : Nat) (multiple : 2 ≤ cores) :
    initial cores size < cores := by unfold initial capacity; omega

theorem wire_initial (cores size : Nat) :
    plan (.arr [.num ⟨.ofNat cores,0⟩,.num ⟨.ofNat size,0⟩]) =
      .ok (.num (min size (max 1 (cores - 1)) : Nat)) := by rfl

theorem wire_refill (read : String → Bool) :
    follow read (rules.get "refill") = .str (
      if read "failed" && read "idle" then "stop" else if read "pending" then "run"
      else if read "idle" then "resolve" else "wait") := by
  change follow read (refill.encode id Json.str) = _
  rw [ArbEdge.follow_correct refill id Json.str read (by intro; rfl)]
  change Json.str (refill.run read) = _
  simp [refill,ArbNodeFlags.requireAll_run,Tree.run]

theorem finished_iff (read : String → Bool) :
    follow read (rules.get "refill") = .str "resolve" ↔
      read "failed" = false ∧ read "idle" = true ∧ read "pending" = false := by
  cases a : read "failed" <;> cases b : read "idle" <;> cases c : read "pending" <;>
    simp [wire_refill,a,b,c]

theorem rejected_idle (read : String → Bool) (failed : read "failed") (idle : read "idle") :
    refill.trace read = ["failed","idle"] ∧ follow read (rules.get "refill") = .str "stop" := by
  simp [refill,requireAll,Tree.trace,wire_refill,failed,idle]

def observed (active cursor size : Nat) (failed : Bool) : String → Bool
  | "failed" => failed
  | "idle" => active == 0
  | "pending" => decide (cursor < size)
  | _ => false

/-- A callback releases one slot before checking whether it may refill.
    Only the next unstarted job can be consumed, without increasing the
    number of outstanding calls above the limit. -/
theorem refill_bounds (cores active cursor size : Nat) (failed : Bool)
    (bound : active ≤ capacity cores) (completing : 0 < active)
    (run : follow (observed (active - 1) cursor size failed) (rules.get "refill") = .str "run") :
    cursor + 1 ≤ size ∧ active - 1 + 1 ≤ capacity cores ∧
    (failed → 1 < active) := by
  simp [wire_refill,observed] at run
  split at run <;> simp_all
  split at run <;> simp_all <;> omega

end Vnpm.Api.ArbIdealTasks
