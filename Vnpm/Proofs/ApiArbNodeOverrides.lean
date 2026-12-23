import Vnpm.Api.ArbNodeOverrides
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Proofs.Overrides

namespace Vnpm.Api.ArbNodeOverrides
open ArbDecision

theorem enabled_iff (read : String → Bool) :
    follow read (rules.get "enabled") = .bool (read "scope" && read "value" && read "name") := by
  change follow read (enabled.encode id Json.bool) = _
  simp [enabled,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem incoming_rule (read : String → Bool) :
    follow read (rules.get "applied") =
      .bool (read "scope" && read "name" && read "version" && read "different") := by
  change follow read (applied.encode id Json.bool) = _
  simp [applied,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem verify_root (read : String → Bool) :
    follow read (rules.get "verify") = .bool (read "project" && read "scope") := by
  change follow read (verify.encode id Json.bool) = _
  simp [verify,ArbNodeFlags.wire_any]

theorem conflict_rule (read : String → Bool) :
    follow read (rules.get "conflict") = .bool (read "changed" && read "literal") := by
  change follow read (conflict.encode id Json.bool) = _
  simp [conflict,ArbNodeFlags.wire_any]

theorem direct_error (d : Graph.Dependency) (spec : String) (err : Graph.Error)
    (h : Graph.Overrides.protect true d spec = .error err) :
    follow (fun k => if k == "changed" then spec != d.rawSpec else !spec.startsWith "$")
        (rules.get "conflict") = .bool true ∧
    plan (.arr [.str "conflict",.str d.name,.str d.rawSpec]) =
        .error {code := err.code, message := err.message} := by
  unfold Graph.Overrides.protect at h
  split at h
  · contradiction
  · rename_i diff
    split at h
    · rename_i literal
      cases h
      refine ⟨?_,rfl⟩
      rw [conflict_rule]
      simp at diff literal
      simp [Ne.symm diff,literal]
    · contradiction

theorem remove_same (read : String → Bool) :
    follow read (rules.get "removed") = .bool (read "scope" && read "equal") := by
  change follow read (removed.encode id Json.bool) = _
  simp [removed,ArbNodeFlags.wire_any]

theorem select_rule (read : String → Bool) :
    follow read (rules.get "added") = .str (if read "incoming" then
      if read "current" then
        if read "equal" then "keep"
        else if read "choose" then (if read "same" then "keep" else "replace") else "conflict"
      else "adopt" else "keep") := by
  change follow read (added.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [added,Tree.run]

theorem no_selection_when_equal (read : String → Bool) (eq : read "equal" = true) :
    "choose" ∉ added.trace read := by
  cases i : read "incoming" <;> cases c : read "current" <;> simp [added,Tree.trace,eq,i,c]

theorem walk_nonempty (read : String → Bool) :
    follow read (rules.get "nonempty") = .bool (read "edges" || read "children" || read "fsChildren") := by
  change follow read (nonempty.encode id Json.bool) = _
  simp [nonempty,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem reload_iff (read : String → Bool) :
    follow read (rules.get "reload") = .bool (read "edge" && (read "direct" || read "different")) := by
  change follow read (reload.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases e : read "edge" <;> simp [reload,Tree.run,ArbNodeFlags.anyOf_run,e]

theorem reject_key (name : String) :
    plan (.arr [.str "location",.null,.str name]) = .error invalid := by rfl

end Vnpm.Api.ArbNodeOverrides
