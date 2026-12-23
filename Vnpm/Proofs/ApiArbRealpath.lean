import Vnpm.Api.ArbRealpath
import Vnpm.Proofs.ApiArbEdge

namespace Vnpm.Api.ArbRealpath
open ArbDecision

theorem step_wire (read : String → Bool) :
    follow read (rules.get "step") = .str (step.run read) :=
  ArbEdge.follow_correct step id Json.str read (by intro; rfl)

theorem entry_wire (read : String → Bool) :
    follow read (rules.get "entry") = .str (entry.run read) :=
  ArbEdge.follow_correct entry id Json.str read (by intro; rfl)

theorem limit_first (read : String → Bool) (stop : read "limit" = true) :
    follow read (rules.get "step") = .str "loop" ∧ step.trace read = ["limit"] := by
  simp [step_wire,step,Tree.run,Tree.trace,stop]

theorem cached_first (read : String → Bool) (ok : read "limit" = false)
    (hit : read "known" = true) :
    follow read (rules.get "step") = .str "cached" ∧ step.trace read = ["limit","known"] := by
  simp [step_wire,step,Tree.run,Tree.trace,ok,hit]

theorem child_iff (read : String → Bool) :
    follow read (rules.get "step") = .str "child" ↔
      read "limit" = false ∧ read "known" = false ∧ read "base" = true ∧ read "parent" = true := by
  cases h : read "limit" <;> cases k : read "known" <;> cases b : read "base" <;>
    simp [step_wire,step,Tree.run,h,k,b]

theorem ascend_iff (read : String → Bool) :
    follow read (rules.get "step") = .str "ascend" ↔
      read "limit" = false ∧ read "known" = false ∧ read "base" = true ∧ read "parent" = false := by
  cases h : read "limit" <;> cases k : read "known" <;> cases b : read "base" <;>
    simp [step_wire,step,Tree.run,h,k,b]

theorem root_trace (read : String → Bool) (ok : read "limit" = false)
    (fresh : read "known" = false) (base : read "base" = false) :
    follow read (rules.get "step") = .str "root" ∧
      step.trace read = ["limit","known","base"] := by
  simp [step_wire,step,Tree.run,Tree.trace,ok,fresh,base]

theorem missing_parent (read : String → Bool) (gone : read "missing" = true) :
    follow read (rules.get "entry") = .str "reject" ∧ entry.trace read = ["missing"] := by
  simp [entry_wire,entry,Tree.run,Tree.trace,gone]

theorem load_iff (read : String → Bool) :
    follow read (rules.get "entry") = .str "load" ↔
    read "missing" = false ∧ read "stat" = false := by
  cases h : read "missing" <;> simp [entry_wire,entry,Tree.run,h]

theorem reuse_iff (read : String → Bool) :
    follow read (rules.get "entry") = .str "reuse" ↔
    read "missing" = false ∧ read "stat" = true := by
  cases h : read "missing" <;> simp [entry_wire,entry,Tree.run,h]

theorem link_loop_iff (read : String → Bool) :
    follow read (rules.get "follow") = .str "loop" ↔ read "same" = true := by
  change follow read (followLink.encode id Json.str) = _ ↔ _
  rw [ArbEdge.follow_correct followLink id Json.str read (by intro; rfl)]
  simp [followLink,Tree.run]

theorem ascend_decreases (read : String → Bool) (depth : Nat)
    (limit : read "limit" = decide (maximum < depth))
    (ascend : follow read (rules.get "step") = .str "ascend") :
    maximum + 1 - (depth + 1) < maximum + 1 - depth := by
  have bound := ((ascend_iff read).mp ascend).1
  rw [limit,decide_eq_false_iff_not] at bound
  omega

end Vnpm.Api.ArbRealpath
