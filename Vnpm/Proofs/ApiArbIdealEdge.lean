import Vnpm.Api.ArbIdealEdge
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealEdge
open ArbDecision Resolver.Candidate

theorem wire_cached (read : String → Bool) :
    follow read (rules.get "cached") =
      .bool (read "reuse" && read "known") := by
  change follow read (cached.encode id Json.bool) = _
  simp [cached,ArbNodeFlags.wire_any]

theorem wire_retry (read : String → Bool) :
    follow read (rules.get "retry") =
      .bool (read "advisory" && read "invalid") := by
  change follow read (retry.encode id Json.bool) = _
  simp [retry,ArbNodeFlags.wire_any]

theorem wire_refine (read : String → Bool) :
    follow read (rules.get "refine") =
      .bool (read "second" && read "valid") := by
  change follow read (refine.encode id Json.bool) = _
  simp [refine,ArbNodeFlags.wire_any]

theorem wire_required (read : String → Bool) :
    follow read (rules.get "required") =
      .bool ((read "primary" && read "regular") ||
        (read "advisory" && read "secondary" && read "nonOptional")) := by
  change follow read (required.encode id Json.bool) = _
  simp [required,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_skip (read : String → Bool) :
    follow read (rules.get "skip") =
      .bool (read "global" && read "project") := by
  change follow read (skip.encode id Json.bool) = _
  simp [skip,ArbNodeFlags.wire_any]

theorem wire_available (read : String → Bool) :
    follow read (rules.get "available") =
      .bool (read "found" && read "valid") := by
  change follow read (available.encode id Json.bool) = _
  simp [available,ArbNodeFlags.wire_any]

theorem wire_accept (read : String → Bool) :
    follow read (rules.get "accept") =
      .bool (read "present" && read "satisfies") := by
  change follow read (accept.encode id Json.bool) = _
  simp [accept,ArbNodeFlags.wire_any]

theorem keep_primary (read : String → Bool) (unmet : read "valid" = false) :
    follow read (rules.get "refine") = .bool false := by
  simp [wire_refine,unmet]

theorem no_secondary_read (read : String → Bool) (primary : read "primary") (regular : read "regular") :
    required.trace read = ["primary","regular"] ∧
      follow read (rules.get "required") = .bool true := by
  simp [required,anyOf,alternatives,requireAll,Tree.trace,primary,regular,wire_required]

theorem no_valid_read (read : String → Bool) (alone : read "second" = false) :
    refine.trace read = ["second"] ∧ follow read (rules.get "refine") = .bool false := by
  simp [refine,anyOf,alternatives,requireAll,Tree.trace,alone,wire_refine]

theorem both_demands (first other : Bool) (a b : Graph.Kind) :
    follow (fun k => match k with
        | "primary" => first
        | "regular" => a != .peerOptional
        | "advisory" => true
        | "secondary" => other
        | _ => b != .peerOptional) (rules.get "required") =
      .bool (candidateRequired first a || candidateRequired other b) := by
  rw [wire_required]
  simp [candidateRequired]

end Vnpm.Api.ArbIdealEdge
