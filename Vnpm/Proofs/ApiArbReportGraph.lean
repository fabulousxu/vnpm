import Vnpm.Api.ArbReportGraph
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbReportGraph
open ArbDecision Audit

theorem wire_expand (read : String → Bool) :
    follow read (rules.get "expand") =
      .bool (read "include" && (read "match" && read "fresh")) := by
  change follow read (expand.encode id Json.bool) = _
  simp [expand,ArbNodeFlags.wire_any]

theorem wire_top (read : String → Bool) :
    follow read (rules.get "top") =
      .bool (read "parent" && read "new") := by
  change follow read (top.encode id Json.bool) = _
  simp [top,ArbNodeFlags.wire_any]

theorem wire_track (read : String → Bool) :
    follow read (rules.get "track") = .str (if read "normal" then "window" else "retain") := by
  change follow read (track.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  rfl

theorem wire_close (read : String → Bool) :
    follow read (rules.get "close") = .str (if read "empty" then "drop" else "trim") := by
  change follow read (close.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  rfl

theorem range_identity (name a b : String) : key name a = key name b ↔ a = b := by
  simp [key]

theorem excluded (read : String → Bool) (ignored : read "include" = false) :
    expand.trace read = ["include"] ∧ follow read (rules.get "expand") = .bool false := by
  rw [wire_expand]
  simp [expand,anyOf,alternatives,requireAll,Tree.trace,ignored]

theorem miss (read : String → Bool) (keep : read "include" = true) (missed : read "match" = false) :
    expand.trace read = ["include","match"] ∧ follow read (rules.get "expand") = .bool false := by
  rw [wire_expand]
  simp [expand,anyOf,alternatives,requireAll,Tree.trace,keep,missed]

def facts (e : Evidence) (a : Advisory) (n : Graph.Node) (take : Bool) : String → Bool
  | "include" => take
  | "match" => a.test n.version
  | _ => !e.nodes.any (·.location == n.location)

theorem cli_expand (e : Evidence) (a : Advisory) (n : Graph.Node) (take : Bool) :
    follow (facts e a n take) (rules.get "expand") = .bool (take && e.affected a n) := by
  rw [wire_expand]
  rfl

theorem once (e : Evidence) (a : Advisory) (n : Graph.Node) (take : Bool)
    (known : n ∈ e.nodes) :
    follow (facts e a n take) (rules.get "expand") = .bool false := by
  rw [cli_expand]
  have hit : e.nodes.any (·.location == n.location) = true := List.any_eq_true.mpr ⟨n,known,by simp⟩
  simp [Evidence.affected,hit]

theorem cli_top (e : Evidence) (node : Graph.Node) :
    follow (fun k => if k == "parent" then node.isTop else !e.tops.contains node.location)
      (rules.get "top") = .bool (node.isTop && !e.tops.contains node.location) := by
  rw [wire_top]
  rfl

theorem retained (e : Evidence) (a : Advisory) :
    a ∈ e.trim.reasons ↔ a ∈ e.reasons ∧ ∃ n ∈ e.nodes, a.test n.version = true := by
  simp [Evidence.trim,Evidence.relevant,List.any_eq_true]

end Vnpm.Api.ArbReportGraph
