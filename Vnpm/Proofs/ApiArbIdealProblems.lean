import Vnpm.Api.ArbIdealProblems
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealProblems
open ArbDecision

theorem wire_owner (read : String → Bool) :
    follow read (rules.get "local") = .bool (read "project" || read "workspace") := by
  change follow read (localOwner.encode id Json.bool) = _
  simp [localOwner,ArbNodeFlags.wire_any]

theorem wire_issue (read : String → Bool) :
    follow read (rules.get "issue") = .bool (
      if read "bundled" then false
      else if read "present" && read "failed" then false
      else if read "missing" then read "regular" || read "explicit"
      else if read "invalid" then read "regular" || read "saving" || read "requested"
      else if read "workspace" then false
      else read "named" || (read "report" && read "vulnerable") || read "explicit") := by
  change follow read (issue.encode id Json.bool) = _
  rw [ArbEdge.follow_correct issue id Json.bool read (by intro; rfl)]
  change Json.bool (issue.run read) = _
  simp [issue,Tree.run,ArbNodeFlags.requireAll_run,absent,broken,refresh,
    ArbNodeFlags.anyOf_run,Bool.or_assoc]

def facts (t : Graph.Tree) (s : Resolver.Settings) (f : Graph.Locations) (e : Graph.Edge)
    (n : Option Graph.Node) : String → Bool
  | "bundled" => Resolver.bundled t e
  | "present" => n.isSome
  | "failed" => n.any (fun x => f.contains x.location)
  | "missing" => n.isNone
  | "regular" => e.kind != .peerOptional
  | "explicit" => s.requestedEdge e
  | "invalid" => e.problem.isSome
  | "saving" => s.save
  | "requested" => s.requested
  | "workspace" => n.any (·.workspace)
  | "named" => s.placement.updateNames.contains e.name
  | "report" => true
  | "vulnerable" => n.any s.vulnerable
  | _ => false

theorem cli_problem (t : Graph.Tree) (s : Resolver.Settings) (f : Graph.Locations) (e : Graph.Edge) :
    follow (facts t s f e (e.dest.bind t.node?)) (rules.get "issue") =
      .bool (Resolver.problem t s f e) := by
  rw [wire_issue]
  cases h : e.dest.bind t.node? with
  | none => simp [facts,Resolver.problem,h]
  | some n =>
    cases w : n.workspace <;>
      simp [facts,Resolver.problem,Resolver.Settings.ignoreOptionalPeer,Resolver.Settings.refresh,h,w,
        bne,Bool.or_assoc,Bool.or_comm,Bool.or_left_comm]

theorem failed_skipped (read : String → Bool) (own : read "bundled" = false)
    (present : read "present") (failed : read "failed") :
    issue.trace read = ["bundled","present","failed"] ∧
    follow read (rules.get "issue") = .bool false := by
  simp [issue,requireAll,Tree.trace,own,present,failed,wire_issue]

theorem wire_retry (read : String → Bool) :
    follow read (rules.get "retry") =
      .bool (read "named" || read "explicit" || (read "present" && read "vulnerable")) := by
  change follow read (retry.encode id Json.bool) = _
  simp [retry,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem wire_search (read : String → Bool) :
    follow read (rules.get "search") =
      .bool (read "unresolved" && read "peerOptional" && read "implicit") := by
  change follow read (search.encode id Json.bool) = _
  simp [search,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_eligible (read : String → Bool) :
    follow read (rules.get "eligible") =
      .bool (read "name" && read "outside" && read "satisfies") := by
  change follow read (eligible.encode id Json.bool) = _
  simp [eligible,ArbNodeFlags.wire_any,Bool.and_assoc]

end Vnpm.Api.ArbIdealProblems
