import Vnpm.Api.ArbPlacement
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Proofs.CanPlace

namespace Vnpm.Api.ArbPlacement
open ArbDecision Resolver

theorem candidate_error (ctx : Context) (a : Attempt) (parent : Graph.Node)
    (target : ctx.tree.node? a.target = some parent) (bad : a.dep.error.isSome = true)
    (read : String → Bool) (observed : read "error" = a.dep.error.isSome)
    (old : read "current" = (child? ctx.tree a.target a.edge.name).isSome) :
    ∃ decision, ctx.step a = .ok (.done decision) ∧
      follow read (rules.get "initial") = .str decision.label ∧ initial.trace read = ["error","current"] := by
  refine ⟨_, error_candidate ctx a parent target bad, ?_⟩
  change follow read (initial.encode id Json.str) = _ ∧ _
  rw [ArbEdge.follow_correct initial id Json.str read (by intro; rfl)]
  rw [bad] at observed
  rw [← old]
  cases h : read "current" <;> simp [initial,Tree.run,Tree.trace,observed,h]

theorem target_conflict (read : String → Bool) (healthy : read "error" = false)
    (declared : read "declared" = true) (peer : read "peer" = true) (nested : read "nested" = true) :
    follow read (rules.get "initial") = .str Choice.conflict.label ∧
      initial.trace read = ["error","declared","peer","nested"] := by
  change follow read (initial.encode id Json.str) = _ ∧ _
  rw [ArbEdge.follow_correct initial id Json.str read (by intro; rfl)]
  simp [initial,Tree.run,Tree.trace,requireAll,healthy,declared,peer,nested]

theorem vacant_rejection (read : String → Bool) :
    follow read (clearTarget.encode id Json.str) = .str
      (if read "current" then "current"
       else if read "declared" && read "incompatible" && read "different" then Choice.conflict.label
       else "empty") := by
  rw [ArbEdge.follow_correct clearTarget id Json.str read (by intro; rfl)]
  simp [clearTarget,Tree.run,ArbNodeFlags.requireAll_run,and_assoc]

theorem equivalent_policy (read : String → Bool) :
    follow read (rules.get "duplicate") = .str
      (if read "matches" && (read "satisfied" || read "override")
       then if read "explicit" then Choice.replace.label else Choice.keep.label
       else "compare") := by
  change follow read (duplicate.encode id Json.str) = _
  rw [ArbEdge.follow_correct duplicate id Json.str read (by intro; rfl)]
  cases m : read "matches" <;> cases s : read "satisfied" <;> simp [duplicate,Tree.run,m,s]

theorem comparison (a b : Graph.Node) (result : Ordering)
    (ok : compareVersions a b = some result) :
    plan (.arr [.str "string",.str a.version,.str "string",.str b.version]) =
      .ok (.bool (result == .lt)) := by
  unfold compareVersions at ok
  cases ha : SemVer.parse a.version <;> cases hb : SemVer.parse b.version <;>
    simp [ha,hb] at ok
  subst result
  simp [plan,ArbNodeRelations.order,ArbNodeRelations.version,ha,hb,bind,Except.bind,pure,Except.pure]

def observations (order : Option Ordering) (affected fixed : Bool) : String → Bool
  | "versions" => order.isSome
  | "older" => order == some .lt
  | "affected" => affected
  | "fixed" => fixed
  | _ => false

theorem allow_upgrade (order : Option Ordering) (affected fixed : Bool) :
    follow (observations order affected fixed) (rules.get "upgrade") = .bool
      (order == some .gt || order == some .eq || (order == some .lt && affected && fixed)) := by
  change follow _ (upgrade.encode id Json.bool) = _
  rw [ArbEdge.follow_correct upgrade id Json.bool _ (by intro; rfl)]
  cases order with
  | none => rfl
  | some value => cases value <;> simp [upgrade,Tree.run,observations,ArbNodeFlags.anyOf_run]

theorem keep_current (read : String → Bool) :
    follow read (rules.get "keep") = .bool (read "satisfied" && (read "implicit" || read "prefer")) := by
  change follow read (keep.encode id Json.bool) = _
  rw [ArbEdge.follow_correct keep id Json.bool read (by intro; rfl)]
  cases h : read "satisfied" <;> simp [keep,Tree.run,ArbNodeFlags.anyOf_run,h]

theorem deepest_before_move (read : String → Bool) (above : read "deepest" = false) :
    follow read (rules.get "fallback") = .str Choice.conflict.label ∧ fallback.trace read = ["deepest"] := by
  change follow read (fallback.encode id Json.str) = _ ∧ _
  rw [ArbEdge.follow_correct fallback id Json.str read (by intro; rfl)]
  simp [fallback,Tree.run,Tree.trace,above]

theorem shadow_conflict (read : String → Bool) :
    follow read (rules.get "shadowed") =
      .bool (read "descendant" && read "valid" && read "rejects") := by
  change follow read (shadowed.encode id Json.bool) = _
  simp [shadowed,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem early_replace (read : String → Bool) :
    follow read (rules.get "first") =
      .bool (read "upgrade" && read "replaceable" && read "peers") := by
  change follow read (first.encode id Json.bool) = _
  simp [first,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem later_replace (read : String → Bool) :
    follow read (rules.get "retry") =
      .bool (read "prefer" && read "lower" && read "replaceable" && read "peers") := by
  change follow read (retry.encode id Json.bool) = _
  simp [retry,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem peer_path (read : String → Bool) :
    follow read (rules.get "descend") =
      .bool (read "peer" && read "target" && read "fresh") := by
  change follow read (descend.encode id Json.bool) = _
  simp [descend,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem nesting_blocked (read : String → Bool) :
    follow read (rules.get "blocked") =
      .bool (read "deepest" || read "below") := by
  change follow read (blocked.encode id Json.bool) = _
  simp [blocked,ArbNodeFlags.wire_any]

theorem entry_ignored (read : String → Bool) :
    follow read (rules.get "ignored") =
      .bool (read "edge" || read "entry") := by
  change follow read (ignored.encode id Json.bool) = _
  simp [ignored,ArbNodeFlags.wire_any]

theorem valid_peers (read : String → Bool) :
    follow read (rules.get "relevant") =
      .bool (read "peer" && read "valid") := by
  change follow read (relevant.encode id Json.bool) = _
  simp [relevant,ArbNodeFlags.wire_any]

theorem move_policy (read : String → Bool) :
    follow read (rules.get "move") = .str
      (if read "replacement" then if read "satisfied" then "next" else "conflict"
       else if read "target" then "walk" else "next") := by
  change follow read (move.encode id Json.str) = _
  rw [ArbEdge.follow_correct move id Json.str read (by intro; rfl)]
  simp [move,Tree.run]

theorem peer_outcome (state : Choice) (failed : Bool) :
    let result := follow (fun _ => failed) (rules.get "conclude")
    (result = .str "original" ∧ (Step.peers state).finish failed = state) ∨
    (result = .str Choice.conflict.label ∧ (Step.peers state).finish failed = .conflict) := by
  change (follow _ (conclude.encode id Json.str) = _ ∧ _) ∨
    (follow _ (conclude.encode id Json.str) = _ ∧ _)
  rw [ArbEdge.follow_correct conclude id Json.str _ (by intro; rfl)]
  cases failed
  · exact .inl ⟨rfl,rfl⟩
  · exact .inr ⟨rfl,rfl⟩

end Vnpm.Api.ArbPlacement
