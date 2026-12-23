import Vnpm.Api.ArbIdealUpdates
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealUpdates
open ArbDecision

theorem wire_enqueue (read : String → Bool) :
    follow read (rules.get "enqueue") =
      .bool (read "local" && read "names") := by
  change follow read (enqueue.encode id Json.bool) = _
  simp [enqueue,ArbNodeFlags.wire_any]

theorem wire_affected (read : String → Bool) :
    follow read (rules.get "affected") =
      .bool (read "named" && read "nested" && read "outside") := by
  change follow read (affected.encode id Json.bool) = _
  simp [affected,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_link (read : String → Bool) :
    follow read (rules.get "link") =
      .bool (read "exists" && read "symbolic") := by
  change follow read (link.encode id Json.bool) = _
  simp [link,ArbNodeFlags.wire_any]

theorem wire_include (read : String → Bool) :
    follow read (rules.get "include") = .bool (read "all" || read "named") := by
  change follow read (includeName.encode id Json.bool) = _
  simp [includeName,ArbNodeFlags.wire_any]

theorem wire_scan (read : String → Bool) :
    follow read (rules.get "scan") = .bool (read "global" && (read "all" || read "names")) := by
  change follow read (scan.encode id Json.bool) = _
  rw [ArbEdge.follow_correct scan id Json.bool read (by intro; rfl)]
  change Json.bool (scan.run read) = _
  simp [scan,ArbNodeFlags.requireAll_run,ArbNodeFlags.anyOf_run,Tree.run]

theorem disjoint (read : String → Bool) (mode : read "local" = !read "global") :
    ¬ (follow read (rules.get "enqueue") = .bool true ∧
       follow read (rules.get "scan") = .bool true) := by
  cases h : read "global" <;> simp [wire_enqueue,wire_scan,mode,h]

theorem skip_top (read : String → Bool) (named : read "named") (top : read "nested" = false) :
    affected.trace read = ["named","nested"] ∧
    follow read (rules.get "affected") = .bool false := by
  simp [affected,anyOf,alternatives,requireAll,Tree.trace,wire_affected,named,top]

theorem missing_stat (read : String → Bool) (missing : read "exists" = false) :
    link.trace read = ["exists"] ∧ follow read (rules.get "link") = .bool false := by
  simp [link,anyOf,alternatives,requireAll,Tree.trace,wire_link,missing]

theorem dependency_wire (target : Option String) :
    plan (.arr (target.toList.map Json.str)) =
      .ok (.str (target.map ("file:" ++ ·) |>.getD "*")) := by
  cases target <;> rfl

end Vnpm.Api.ArbIdealUpdates
