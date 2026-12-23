import Vnpm.Api.ArbReportInventory
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Proofs.AuditBulk

namespace Vnpm.Api.ArbReportInventory
open ArbDecision Audit

theorem wire_take (read : String → Bool) :
    follow read (rules.get "take") =
      .bool (read "version" && read "nonroot" && read "ordinary" && read "unlinked" &&
        (!(read "filter" && read "nonempty") || read "member") && (read "all" || read "kept")) := by
  change follow read (takeNode.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.bool (takeNode.run read) = _
  simp [takeNode,Tree.run,ArbNodeFlags.requireAll_run,ArbNodeFlags.anyOf_run]
  grind

theorem wire_skip (read : String → Bool) :
    follow read (rules.get "skip") =
      .bool (read "disabled" || read "offline" || read "alone") := by
  change follow read (skip.encode id Json.bool) = _
  simp [skip,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem wire_matches (read : String → Bool) :
    follow read (rules.get "affected") = .bool (read "known" && read "matches") := by
  change follow read (affected.encode id Json.bool) = _
  simp [affected,ArbNodeFlags.wire_any]

theorem offline_skip (read : String → Bool) (offline : read "offline" = true) :
    follow read (rules.get "skip") = .bool true ∧ "alone" ∉ skip.trace read := by
  cases h : read "disabled" <;> simp [wire_skip,offline,h,skip,anyOf,alternatives,requireAll,Tree.trace]

theorem no_version (read : String → Bool) (empty : read "version" = false) :
    takeNode.trace read = ["version"] ∧ follow read (rules.get "take") = .bool false := by
  simp [wire_take,empty,takeNode,requireAll,Tree.trace]

theorem outside (read : String → Bool) (filter : read "filter" = true)
    (active : read "nonempty" = true) (missing : read "member" = false) :
    follow read (rules.get "take") = .bool false := by simp [wire_take,filter,active,missing]

def facts (s : Bulk.Scope) (n : Graph.Node) : String → Bool
  | "version" => !n.version.isEmpty
  | "nonroot" => !n.isRoot
  | "ordinary" => !n.isLink
  | "unlinked" => !s.links.contains n.location
  | "filter" => true
  | "nonempty" => !s.allowed.isEmpty
  | "member" => s.allowed.contains n.location
  | "all" => s.omitted.isEmpty
  | _ => !Resolver.shouldOmit s.tree n s.omitted

theorem cli_selected (s : Bulk.Scope) (n : Graph.Node) :
    follow (facts s n) (rules.get "take") = .bool (s.accepts n) := by
  rw [wire_take]
  cases h : s.omitted <;>
    simp [facts,Bulk.Scope.accepts,h,Resolver.shouldOmit,Resolver.omitFlags]

theorem counts_agree (flags : List Graph.Flags) :
    counts flags.length (flags.map (·, false)) = dependencies flags := by
  simp [counts,dependencies,List.countP_map,Function.comp_def]
  rfl

theorem first_occurrences (values : List String) (value : String) :
    value ∈ versions values ↔ value ∈ values := by
  simp [versions,Bulk.distinct_member]

theorem unique_versions (values : List String) : (versions values).Nodup :=
  Bulk.unique ..

end Vnpm.Api.ArbReportInventory
