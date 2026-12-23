import Vnpm.Api.ArbIdealPeers
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealPeers
open ArbDecision Resolver.Candidate

theorem wire_ready (read : String → Bool) :
    follow read (rules.get "ready") =
      .bool (read "valid" && read "present") := by
  change follow read (ready.encode id Json.bool) = _
  simp [ready,ArbNodeFlags.wire_any]

theorem wire_allow (read : String → Bool) :
    follow read (rules.get "allow") =
      .bool (read "force" || (read "external" && read "lenient")) := by
  change follow read (allow.encode id Json.bool) = _
  simp [allow,ArbNodeFlags.wire_any]

theorem wire_tolerate (read : String → Bool) :
    follow read (rules.get "tolerate") =
      .bool (read "allow" || read "optional" || read "failed") := by
  change follow read (tolerate.encode id Json.bool) = _
  simp [tolerate,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem wire_omit (read : String → Bool) :
    follow read (rules.get "omit") = .bool (read "missing" || read "satisfies") := by
  change follow read (skipOptional.encode id Json.bool) = _
  simp [skipOptional,ArbNodeFlags.wire_any]

theorem wire_pending (read : String → Bool) :
    follow read (rules.get "pending") = .bool (read "peer" && !(read "valid" && read "present")) := by
  change follow read (pending.encode id Json.bool) = _
  rw [ArbEdge.follow_correct pending id Json.bool read (by intro; rfl)]
  change Json.bool (pending.run read) = _
  cases h : read "peer" <;> cases v : read "valid" <;> cases t : read "present" <;>
    simp [pending,requireAll,Tree.run,h,v,t]

theorem wire_after (read : String → Bool) :
    follow read (rules.get "after") = .str (
      if read "valid" then "next"
      else if read "allow" || read "optional" || read "failed" then "mark"
      else if read "attached" then "fail" else "stop") := by
  change follow read (after.encode id Json.str) = _
  rw [ArbEdge.follow_correct after id Json.str read (by intro; rfl)]
  change Json.str (after.run read) = _
  simp [after,Tree.run,ArbNodeFlags.alternatives_run,Bool.or_assoc]

theorem rechecked (read : String → Bool) (good : read "valid") :
    after.trace read = ["valid"] ∧ follow read (rules.get "after") = .str "next" := by
  simp [after,Tree.trace,good,wire_after]

theorem optional_detached (read : String → Bool) (invalidEdge : read "valid" = false)
    (strict : read "allow" = false) (optional : read "optional") :
    after.trace read = ["valid","allow","optional"] ∧ follow read (rules.get "after") = .str "mark" := by
  simp [after,Tree.trace,alternatives,requireAll,wire_after,invalidEdge,strict,optional]

theorem fail_iff (read : String → Bool) :
    follow read (rules.get "after") = .str "fail" ↔
      read "valid" = false ∧ read "allow" = false ∧ read "optional" = false ∧
      read "failed" = false ∧ read "attached" = true := by
  rw [wire_after]
  split <;> simp_all
  split
  · grind
  · split <;> simp_all <;> grind

theorem resolver_policy (env : Environment) (g : Group) :
    follow (fun key => match key with
      | "force" => env.settings.placement.force
      | "external" => !(g.source.isRoot || g.source.workspace)
      | _ => !env.settings.placement.strict) (rules.get "allow") =
      .bool (tolerates env g) := by
  rw [wire_allow]
  simp [tolerates,Bool.and_assoc]

end Vnpm.Api.ArbIdealPeers
