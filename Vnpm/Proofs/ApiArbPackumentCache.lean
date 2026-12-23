import Vnpm.Api.ArbPackumentCache
import Vnpm.Proofs.ApiArbEdge

namespace Vnpm.Api.ArbPackumentCache
open ArbDecision

theorem budget_bounds (heap : Nat) :
    4 * budget heap ≤ heap ∧ heap < 4 * (budget heap + 1) := by unfold budget; omega

theorem one_entry (heap : Nat) : ceiling heap = heap / 8 ∧ 2 * ceiling heap ≤ budget heap := by
  unfold ceiling budget
  omega

theorem notice (heap : Nat) :
    (rules heap).get "message" = .str (TreeOptions.memory heap) := by rfl

def readSize (n : Nat) : String → Bool
  | "known" => n != 0
  | "small" => n < small
  | "medium" => n < large
  | _ => false

theorem wire_band (heap n : Nat) :
    follow (readSize n) ((rules heap).get "band") =
      .str (band.run (readSize n)).key := by
  change follow _ (band.encode id (Json.str ∘ Band.key)) = _
  rw [ArbEdge.follow_correct band id (Json.str ∘ Band.key) _ (by intro; rfl)]
  rfl

theorem unknown_short (read : String → Bool) (h : read "known" = false) :
    band.trace read = ["known"] ∧ band.run read = .bypass := by simp [band,Tree.trace,Tree.run,h]

theorem bypass_exact (n : Nat) : band.run (readSize n) = .bypass ↔ n = 0 ∨ large ≤ n := by
  simp [band,Tree.run,readSize]
  unfold small large
  by_cases a : n < 10000
  · simp [a]; omega
  · by_cases b : n < 1000000 <;> simp [a,b] <;> omega

theorem positive_small (n : Nat) (lo : 0 < n) (hi : n < small) :
    band.run (readSize n) = .double ∧ Band.double.weight n = n + n := by
  simp [band,Tree.run,readSize,hi,Nat.ne_of_gt lo,Band.weight]
  omega

theorem medium_bounds (n : Nat) (lo : small ≤ n) (hi : n < large) :
    band.run (readSize n) = .estimate ∧
      2 * Band.estimate.weight n ≤ 3 * n ∧ 3 * n < 2 * (Band.estimate.weight n + 1) := by
  have nz : n ≠ 0 := by unfold small at lo; omega
  simp [band,Tree.run,readSize,hi,Nat.not_lt_of_ge lo,nz,Band.weight]
  omega

theorem over_limit (limit : Nat) : limit < Band.bypass.weight limit := Nat.lt_succ_self _

theorem computed_weight (b : Band) (n : Nat) (fits : b.weight n ≤ 9007199254740991) :
    plan (.arr [.str b.key,.num ⟨.ofNat n,0⟩]) = .ok (.num (b.weight n)) := by
  have found : [Band.bypass,.double,.estimate].find? (fun c => c.key == b.key) = some b := by
    cases b <;> decide
  change weight b.key n = _
  simp [weight,found,Nat.not_lt_of_ge fits,pure,Except.pure]

end Vnpm.Api.ArbPackumentCache
