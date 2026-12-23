import Vnpm.Api.ArbDiffScope
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbDiffScope
open ArbDecision

theorem accepted_iff (read : String → Bool) :
    follow read (rules.get "accepted") =
      .bool (read "ideal" || read "actual") := by
  change follow read (accepted.encode id Json.bool) = _
  simp [accepted,ArbNodeFlags.wire_any]

theorem selected_iff (read : String → Bool) :
    follow read (rules.get "include") =
      .bool (read "unfiltered" || read "ideal" || read "actual") := by
  change follow read (selectPair.encode id Json.bool) = _
  simp [selectPair,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem unrestricted (read : String → Bool) (all : read "unfiltered" = true) :
    selectPair.trace read = ["unfiltered"] := by
  simp [selectPair,anyOf,alternatives,requireAll,Tree.trace,all]

theorem root_edge (read : String → Bool) :
    follow read (rules.get "edge") =
      .bool (read "destination" && (read "direct" || read "indirect")) := by
  change follow read (rootEdge.encode id Json.bool) = _
  rw [ArbEdge.follow_correct rootEdge id Json.bool read (by intro; rfl)]
  cases hd : read "destination" <;> simp [rootEdge,Tree.run,ArbNodeFlags.anyOf_run,hd]

theorem unresolved (read : String → Bool) (no : read "destination" = false) :
    rootEdge.trace read = ["destination"] := by
  simp [rootEdge,Tree.trace,no]

theorem selected_seed (linked : Bool) :
    (rules.get (if linked then "seedEdge" else "seed")).items.getLast? = some (.str "selected") := by
  cases linked <;> rfl

theorem seeds_unique (linked : Bool) : (seeds linked).Nodup := by cases linked <;> decide

/-- Interpret the actual push instructions with arbitrary observed
    adjacency lists. Reversal gives the order seen by a LIFO walk. -/
def expand {α : Type} (ideal actual : List α) (target : α) : Json → List α
  | .str "ideal" => ideal
  | .str "actual" => actual
  | .str "target" => [target]
  | _ => []

theorem push_order {α : Type} (ideal actual : List α) (target : α) (link : Bool) :
    (rules.get (if link then "pushLink" else "push")).items.flatMap (expand ideal actual target) =
      ideal ++ actual ++ (if link then [target] else []) := by
  have wire : rules.get (if link then "pushLink" else "push") = names (pushes link) := by
    cases link <;> rfl
  rw [wire]
  cases link <;> simp [names,pushes,Json.items,expand]

theorem pop_order {α : Type} (ideal actual : List α) (target : α) (link : Bool) :
    ((rules.get (if link then "pushLink" else "push")).items.flatMap
      (expand ideal actual target)).reverse =
      (if link then [target] else []) ++ actual.reverse ++ ideal.reverse := by
  rw [push_order]
  cases link <;> simp

theorem enqueued_iff {α : Type} (ideal actual : List α) (target x : α) (link : Bool) :
    x ∈ (rules.get (if link then "pushLink" else "push")).items.flatMap (expand ideal actual target) ↔
      x ∈ ideal ∨ x ∈ actual ∨ (link = true ∧ x = target) := by
  rw [push_order]
  cases link <;> simp

end Vnpm.Api.ArbDiffScope
