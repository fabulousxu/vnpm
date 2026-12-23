import Vnpm.Api.ArbDiffTree
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbDiffTree
open ArbDecision Install

theorem link_iff (read : String → Bool) :
    follow read (rules.get "rootLink") =
      .bool (read "node" && read "root" && read "link") := by
  change follow read (rootLink.encode id Json.bool) = _
  simp [rootLink,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem either (read : String → Bool) :
    follow read (rules.get "present") =
      .bool (read "actual" || read "ideal") := by
  change follow read (present.encode id Json.bool) = _
  simp [present,ArbNodeFlags.wire_any]

theorem graft_iff (read : String → Bool) :
    follow read (rules.get "graft") =
      .bool (read "actual" && read "bundled" && read "nonempty") := by
  change follow read (graft.encode id Json.bool) = _
  simp [graft,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem route_wire (read : String → Bool) :
    follow read (rules.get "route") =
      .str (if read "changed" then if read "removed" then "remove" else "change" else "flatten") := by
  change follow read (route.encode id Json.str) = _
  rw [ArbEdge.follow_correct route id Json.str read (by intro; rfl)]
  cases hc : read "changed" <;> cases hr : read "removed" <;> simp [route,Tree.run,hc,hr]

theorem flatten_iff (read : String → Bool) :
    follow read (rules.get "route") = .str "flatten" ↔ read "changed" = false := by
  cases hc : read "changed" <;> cases hr : read "removed" <;> simp [route_wire,hc,hr]

theorem merged_once : merge.Nodup := by decide

theorem covered (left right : List Nat) (k : Nat) :
    k ∈ order left right ↔ k ∈ left ∨ k ∈ right := by
  simp [order,Diff.keys]
  grind

theorem existing_first (left right : List Nat) : (order left right).take left.length = left := by
  simp [order,Diff.keys]

theorem appended_iff (left right : List Nat) (k : Nat) :
    k ∈ (order left right).drop left.length ↔ k ∈ right ∧ k ∉ left := by
  simp [order,Diff.keys]

theorem unique (left right : List Nat) (hl : left.Nodup) (hr : right.Nodup) :
    (order left right).Nodup := by
  apply List.nodup_append.mpr
  refine ⟨hl,hr.filter _,?_⟩
  intro x hx y hy
  simp at hy
  grind

theorem encode_indices (left right : List Json) (a b : List Nat)
    (hl : left.mapM ArbGather.number = some a)
    (hr : right.mapM ArbGather.number = some b) :
    plan (.arr [.arr left,.arr right]) = .ok (ArbGather.indices (order a b)) := by
  simp [plan,hl,hr]
  rfl

theorem invalid_keys (left right : List Json)
    (bad : left.mapM ArbGather.number = none ∨ right.mapM ArbGather.number = none) :
    plan (.arr [.arr left,.arr right]) = .error invalid := by
  cases hl : left.mapM ArbGather.number <;> cases hr : right.mapM ArbGather.number <;>
    simp [plan,hl,hr] at * <;> rfl

end Vnpm.Api.ArbDiffTree
