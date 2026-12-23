import Vnpm.Api.ArbPlace
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbPlace
open ArbDecision Resolver

theorem unique_inputs : fields.Nodup := by decide

theorem skip_current (read : String → Bool) :
    follow read (rules.get "current") =
      .bool (read "resolved" && read "valid" && read "implicit" && read "unchanged" && read "accepted") := by
  change follow read (current.encode id Json.bool) = _
  simp [current,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem skip_nested_peer (read : String → Bool) :
    follow read (rules.get "skip") =
      .bool (read "nested" && read "declared" && read "peer") := by
  change follow read (skip.encode id Json.bool) = _
  simp [skip,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem warn_conflict (read : String → Bool) :
    follow read (rules.get "warn") =
      .bool (read "peer" && read "invalid") := by
  change follow read (warn.encode id Json.bool) = _
  simp [warn,ArbNodeFlags.wire_any]

theorem cycle_link (read : String → Bool) :
    follow read (rules.get "cycle") =
      .bool (read "same" && read "nested") := by
  change follow read (cycle.encode id Json.bool) = _
  simp [cycle,ArbNodeFlags.wire_any]

theorem shadow_cleanup (read : String → Bool) :
    follow read (rules.get "shadowed") =
      .bool (read "valid" && read "resolved" && read "other") := by
  change follow read (shadowed.encode id Json.bool) = _
  simp [shadowed,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem child_cleanup (read : String → Bool) :
    follow read (rules.get "below") =
      .bool (read "descendant" && read "nested") := by
  change follow read (below.encode id Json.bool) = _
  simp [below,ArbNodeFlags.wire_any]

theorem child_required (read : String → Bool) :
    follow read (rules.get "pending") =
      .bool (read "invalid" && read "peer" && read "clean" && read "available" && read "accepted") := by
  change follow read (pending.encode id Json.bool) = _
  simp [pending,ArbNodeFlags.wire_any,Bool.and_assoc]

def validity (ctx : Context) (opts : Place.Options) (edge : Graph.Edge) : String → Bool
  | "resolved" => edge.dest.isSome
  | "valid" => edge.problem.isNone
  | "implicit" => !ctx.policy.explicitRequest
  | "unchanged" => !opts.updateNames.contains edge.name
  | "accepted" => (edge.dest.bind ctx.tree.node?).any (!ctx.policy.vulnerable ·)
  | _ => false

theorem installed_agrees (ctx : Context) (opts : Place.Options) (edge : Graph.Edge) :
    follow (validity ctx opts edge) (rules.get "current") = .bool (Place.alreadyValid ctx opts edge) := by
  rw [skip_current]
  cases h : edge.dest <;> simp [Place.alreadyValid,validity,h]

theorem stop_at_boundary (read : String → Bool) :
    follow read (rules.get "stop") = .bool
      (read "conflict" || read "error" || read "nested" ||
        (read "shallow" && read "parent" && read "project")) := by
  change follow read (stop.encode id Json.bool) = _
  simp [stop,ArbNodeFlags.wire_any,Bool.or_assoc,Bool.and_assoc]

def strategy (target : Graph.Node) (policy : Place.Strategy) : String → Bool
  | "nested" => policy == .nested
  | "shallow" => policy == .shallow
  | "parent" => target.resolveParent.isSome
  | "project" => target.resolveParent == some ""
  | _ => false

theorem boundary_agrees (target : Graph.Node) (policy : Place.Strategy) :
    follow (strategy target policy) (rules.get "stop") = .bool (Place.boundary policy target) := by
  rw [stop_at_boundary]
  cases h : target.resolveParent <;> simp [strategy,Place.boundary,h]

theorem error_lazy (read : String → Bool) (ok : read "conflict" = false) (bad : read "error" = true) :
    stop.trace read = ["conflict","error"] := by
  simp [stop,anyOf,alternatives,requireAll,Tree.trace,ok,bad]

def decision (trial : Trial) : String → Bool
  | "conflict" => trial.decision.result == .conflict
  | "self" => trial.decision.self == .keep
  | "full" => trial.decision.result == .keep
  | _ => false

theorem keep_agrees (trial : Trial) :
    follow (decision trial) (rules.get "keep") = .bool (Place.effective trial == .keep) := by
  change follow _ (keep.encode id Json.bool) = _
  rw [ArbEdge.follow_correct keep id Json.bool _ (by intro; rfl)]
  cases h : trial.decision.result <;>
    simp [keep,Tree.run,ArbNodeFlags.anyOf_run,decision,Place.effective,h]

theorem no_peer_fetch (read : String → Bool) (bad : read "invalid" = true)
    (peer : read "peer" = true) (conflict : read "clean" = false) :
    pending.trace read = ["invalid","peer","clean"] := by
  simp [pending,anyOf,alternatives,requireAll,Tree.trace,bad,peer,conflict]

end Vnpm.Api.ArbPlace
