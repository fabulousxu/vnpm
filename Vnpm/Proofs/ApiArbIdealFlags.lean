import Vnpm.Api.ArbIdealFlags
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Resolver.Ideal

namespace Vnpm.Api.ArbIdealFlags
open ArbDecision Resolver

theorem trash_candidate (read : String → Bool) :
    follow read (rules.get "excluded") =
      .bool (read "parent" && read "dependency" && read "outside" && read "active") := by
  change follow read (excluded.encode id Json.bool) = _
  simp [excluded,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem keep_root (read : String → Bool) (root : read "parent" = false) :
    excluded.trace read = ["parent"] ∧ follow read (rules.get "excluded") = .bool false := by
  simp [excluded,anyOf,alternatives,requireAll,Tree.trace,trash_candidate,root]

theorem keep_member (read : String → Bool)
    (p : read "parent") (n : read "dependency") (k : read "outside" = false) :
    excluded.trace read = ["parent","dependency","outside"] ∧
      follow read (rules.get "excluded") = .bool false := by
  simp [excluded,anyOf,alternatives,requireAll,Tree.trace,trash_candidate,p,n,k]

theorem load_failure (read : String → Bool) :
    follow read (rules.get "failure") = .str (if read "optional" then "disable" else "throw") := by
  change follow read (failure.encode id Json.str) = _
  rw [ArbEdge.follow_correct failure id Json.str read (by intro; rfl)]
  simp [failure,Tree.run]

theorem once (d c s p : Bool) : ((steps d c s p).map Step.name).Nodup := by
  cases d <;> cases c <;> cases s <;> cases p <;> decide

theorem fresh (c s p : Bool) : steps false c s p = [.calculate] := by
  simp [steps]

theorem reset_iff (d c s p : Bool) : Step.reset ∈ steps d c s p ↔ d ∧ c := by
  cases d <;> cases c <;> cases s <;> cases p <;> decide

theorem reset_before_calculation (s p : Bool) :
    [.reset,.calculate] <+: steps true true s p := by
  cases s <;> cases p <;> decide

theorem no_mutation (s p : Bool) :
    (steps true false s p).head? = some .root ∧ Step.calculate ∉ steps true false s p := by
  cases s <;> cases p <;> decide

theorem auto_prune_iff (d c s p : Bool) : Step.prune ∈ steps d c s p ↔ p ∧ d ∧ (c ∨ s) := by
  cases d <;> cases c <;> cases s <;> cases p <;> decide

theorem final_prune (d c s p : Bool) (h : Step.prune ∈ steps d c s p) :
    (steps d c s p).getLast? = some .prune := by
  cases d <;> cases c <;> cases s <;> cases p <;> simp_all [steps]

theorem native_prune (w : Ideal.Work) (s : Settings) :
    Ideal.needsPrune w s ↔
      s.pruneAll ∨ Step.prune ∈ steps s.loaded w.changed s.suspect s.prune := by
  simp [Ideal.needsPrune,auto_prune_iff,and_assoc]

end Vnpm.Api.ArbIdealFlags
