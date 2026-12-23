import Vnpm.Api.ArbLink
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbLink
open ArbDecision

theorem can_construct (read : String → Bool) :
    follow read (rules.get "valid") =
      .bool (read "real" || (read "target" && read "path")) := by
  change follow read (valid.encode id Json.bool) = _
  simp [valid,ArbNodeFlags.wire_any]

theorem unlink_incoming (read : String → Bool) :
    follow read (rules.get "unlink") =
      .bool (read "current" && read "incoming") := by
  change follow read (unlink.encode id Json.bool) = _
  simp [unlink,ArbNodeFlags.wire_any]

theorem relative_path (read : String → Bool) :
    follow read (rules.get "resolved") =
      .bool (read "path" && read "real") := by
  change follow read (resolved.encode id Json.bool) = _
  simp [resolved,ArbNodeFlags.wire_any]

theorem forward_guard (read : String → Bool) :
    follow read (rules.get "forward") =
      .bool (read "target" && read "rules") := by
  change follow read (forward.encode id Json.bool) = _
  simp [forward,ArbNodeFlags.wire_any]

theorem root_precedence (read : String → Bool) :
    follow read (rules.get "origin") = .str (if read "root" then "root"
      else if read "parent" then "parent" else if read "fs" then "fs"
      else if read "target" then "target" else "none") := by
  change follow read (origin.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.str (origin.run read) = _
  cases h0 : read "root" <;> cases h1 : read "parent" <;> cases h2 : read "fs" <;> cases h3 : read "target" <;>
    simp [origin,Tree.run,h0,h1,h2,h3]

theorem first_target (read : String → Bool) :
    follow read (rules.get "initial") = .str (if read "given" then "given"
      else if read "root" then "root" else "new") := by
  change follow read (initial.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.str (initial.run read) = _
  cases h0 : read "given" <;> cases h1 : read "root" <;>
    simp [initial,Tree.run,h0,h1]

theorem target_action (read : String → Bool) :
    follow read (rules.get "update") = .str (if read "same" then "keep"
      else if read "next" then (if read "located" then "move" else "pending")
      else "remove") := by
  change follow read (update.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.str (update.run read) = _
  cases h0 : read "same" <;> cases h1 : read "next" <;> cases h2 : read "located" <;>
    simp [update,Tree.run,h0,h1,h2]

theorem visit_rule (read : String → Bool) :
    follow read (rules.get "visit") = .str (if read "match" then "apply"
      else if read "target" then "push" else "skip") := by
  change follow read (visit.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.str (visit.run read) = _
  cases h0 : read "match" <;> cases h1 : read "target" <;>
    simp [visit,Tree.run,h0,h1]

theorem unchanged_stops (read : String → Bool) (same : read "same") :
    update.trace read = ["same"] := by simp [update,Tree.trace,same]

theorem matched_stops (read : String → Bool) (matched : read "match") :
    visit.trace read = ["match"] ∧ follow read (rules.get "visit") = .str "apply" := by
  simp [visit_rule,visit,Tree.trace,matched]

end Vnpm.Api.ArbLink
