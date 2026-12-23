import Vnpm.Api.ArbPlacePrune
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbPlacePrune
open ArbDecision Resolver

theorem obsolete_edges (read : String → Bool) :
    follow read (rules.get "retired") =
      .bool (read "absent" && read "resolved") := by
  change follow read (retired.encode id Json.bool) = _
  simp [retired,ArbNodeFlags.wire_any]

theorem conflict_candidate (read : String → Bool) :
    follow read (rules.get "affected") =
      .bool (read "rejected" && read "peer" && read "local" && read "clean") := by
  change follow read (affected.encode id Json.bool) = _
  simp [affected,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem not_project_owned (read : String → Bool) :
    follow read (rules.get "movable") =
      .bool (read "lower" && read "external" && read "ordinary") := by
  change follow read (movable.encode id Json.bool) = _
  simp [movable,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem peer_release (read : String → Bool) :
    follow read (rules.get "released") =
      .bool (read "different" && read "clean") := by
  change follow read (released.encode id Json.bool) = _
  simp [released,ArbNodeFlags.wire_any]

theorem broken_root (read : String → Bool) :
    follow read (rules.get "invalidEdge") =
      .bool (read "resolved" && read "invalid") := by
  change follow read (invalidEdge.encode id Json.bool) = _
  simp [invalidEdge,ArbNodeFlags.wire_any]

theorem exclusive_edges (read : String → Bool) :
    follow read (rules.get "exclusive") =
      .bool (read "different" && read "valid") := by
  change follow read (exclusive.encode id Json.bool) = _
  simp [exclusive,ArbNodeFlags.wire_any]

theorem prune_edges (read : String → Bool) :
    follow read (rules.get "prune") =
      .bool (read "outside" && read "different" && read "valid") := by
  change follow read (prune.encode id Json.bool) = _
  simp [prune,ArbNodeFlags.wire_any,Bool.and_assoc]

def readEdge (loc : String) (e : Graph.Edge) : String → Bool
  | "different" => e.dest != some loc
  | "valid" => e.problem.isNone
  | "outside" => e.src != loc
  | _ => false

theorem exclusive_closure (t : Graph.Tree) (loc : String) :
    gather t [loc] (fun e => exclusive.run (readEdge loc e)) = Mutation.exclusive t loc := by
  unfold Mutation.exclusive
  apply congrArg (gather t [loc])
  funext e
  simp [exclusive,ArbNodeFlags.anyOf_run,readEdge]

theorem affected_closure (t : Graph.Tree) (loc : String) (roots : List String) :
    gather t roots (fun e => prune.run (readEdge loc e)) =
      gather t roots (fun e => e.src != loc && e.dest != some loc && e.problem.isNone) := by
  apply congrArg (gather t roots)
  funext e
  simp [prune,ArbNodeFlags.anyOf_run,readEdge,Bool.and_assoc]

theorem removal_first (read : String → Bool) (eligible : read "removable" = true) :
    follow read (rules.get "action") = .str "drop" ∧ action.trace read = ["removable"] := by
  change follow read (action.encode id Json.str) = _ ∧ _
  rw [ArbEdge.follow_correct action id Json.str read (by intro; rfl)]
  simp [action,Tree.run,Tree.trace,eligible]

theorem visit_policy (read : String → Bool) (kept : read "removable" = false) :
    follow read (rules.get "action") = .str (if read "descend" then "visit" else "stop") := by
  change follow read (action.encode id Json.str) = _
  rw [ArbEdge.follow_correct action id Json.str read (by intro; rfl)]
  simp [action,Tree.run,kept]

theorem invalid_reference (read : String → Bool) (unresolved : read "resolved" = false) :
    invalidEdge.trace read = ["resolved"] := by
  simp [invalidEdge,anyOf,alternatives,requireAll,Tree.trace,unresolved]

end Vnpm.Api.ArbPlacePrune
