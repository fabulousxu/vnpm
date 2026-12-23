import Vnpm.Api.ArbLockSave
import Vnpm.Proofs.ApiArbEdge

namespace Vnpm.Api.ArbLockSave
open ArbDecision

theorem conversion_rule (read : String → Bool) :
    follow read (rules.get "warn") =
      .bool (!read "hidden" && read "original" && read "different") := by
  change follow read (warn.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases h : read "hidden" <;> cases p : read "original" <;> simp [warn,Tree.run,h,p]

theorem no_hidden_reads (read : String → Bool) (hidden : read "hidden" = true) :
    warn.trace read = ["hidden"] ∧ follow read (rules.get "warn") = .bool false := by
  simp [conversion_rule,warn,Tree.trace,hidden]

theorem original_required (read : String → Bool) (h : read "original" = false) :
    "different" ∉ warn.trace read ∧ follow read (rules.get "warn") = .bool false := by
  cases visible : read "hidden" <;> simp [conversion_rule,warn,Tree.trace,visible,h]

theorem write_yarn_iff (read : String → Bool) :
    follow read (rules.get "yarn") = .str "write" ↔ read "present" = true ∧ read "nonempty" = true := by
  change follow read (yarn.encode id Json.str) = _ ↔ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases p : read "present" <;> cases n : read "nonempty" <;> simp [yarn,Tree.run,p,n]

theorem absent_yarn_lazy (read : String → Bool) (h : read "present" = false) :
    yarn.trace read = ["present"] ∧ follow read (rules.get "yarn") = .str "value" := by
  change _ ∧ follow read (yarn.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [yarn,Tree.trace,Tree.run,h]

theorem optional_only_when_absent (read : String → Bool) :
    follow read (rules.get "missing") = .bool (read "hidden" && read "absent") := by
  change follow read (missing.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases h : read "hidden" <;> simp [missing,Tree.run,h]

theorem create_only_missing (entry : Document.Target) :
    target entry = .ok (.bool true) ↔ entry = .absent := by
  cases entry with
  | absent => exact ⟨fun _ => rfl,fun _ => rfl⟩
  | present regular single =>
    cases regular <;> cases single <;> exact ⟨nofun,nofun⟩

theorem update_only_regular (regular single : Bool) :
    plan (.arr [.str "target",.arr [.bool regular,.bool single]]) = .ok (.bool false) ↔
      regular = true ∧ single = true := by
  cases regular <;> cases single <;>
    first | exact ⟨fun _ => ⟨rfl,rfl⟩,fun _ => rfl⟩ | exact ⟨nofun,by simp⟩

theorem protect_other_targets (regular single : Bool) (h : regular = false ∨ single = false) :
    plan (.arr [.str "target",.arr [.bool regular,.bool single]]) = .error Document.unsafeFile := by
  cases regular <;> cases single <;> first | rfl | simp at h

theorem invalid_metadata (single : Bool) :
    plan (.arr [.str "target",.arr [.null,.bool single]]) = .error invalid := by rfl

end Vnpm.Api.ArbLockSave
