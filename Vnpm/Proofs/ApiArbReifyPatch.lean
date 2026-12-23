import Vnpm.Api.ArbReifyPatch
import Vnpm.Proofs.ApiArbReifyFailure

namespace Vnpm.Api.ArbReifyPatch
open ArbDecision Runtime.PatchApply

theorem wire_action (read : String → Bool) :
    follow read (rules.get "action") = .str (if read "internal" then "throw"
      else if read "ignore" then (if read "store" then "reject" else "clear") else "throw") := by
  change follow read (action.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.str (action.run read) = _
  simp [action,Tree.run]

theorem clear_iff (read : String → Bool) :
    follow read (rules.get "action") = .str "clear" ↔
      read "internal" = false ∧ read "ignore" = true ∧ read "store" = false := by
  rw [wire_action]
  cases i : read "internal" <;> cases h : read "ignore" <;> cases s : read "store" <;> simp

theorem no_store_skip (read : String → Bool) (linked : read "store") :
    follow read (rules.get "action") ≠ .str "clear" := by
  simp [clear_iff,linked,Ne]

theorem internal_short (read : String → Bool) (stop : read "internal") :
    action.trace read = ["internal"] ∧ follow read (rules.get "action") = .str "throw" := by
  simp [wire_action,action,Tree.trace,stop]

theorem verify_iff (name path : String) (expected : Option String) (actual : String) :
    verify name path expected actual = .ok .null ↔ expected = some actual := by
  simp [verify]

theorem mismatch_error (name path expected actual : String) (changed : expected ≠ actual) :
    plan (.arr [.str "verify",.str name,.str path,.str expected,.str actual]) =
      .error (issue name path (mismatch path)) := by
  simp [plan,verify,changed]

theorem absent_integrity (name path actual : String) :
    plan (.arr [.str "verify",.str name,.str path,.null,.str actual]) =
      .error (issue name path (mismatch path)) := rfl

def fatal (e : Api.Error) :=
  follow (ArbReifyFailure.fields true (some e.code)) (ArbReifyFailure.rules.get "rejection") = .bool true

theorem missing_fatal (name path : String) :
    ∃ e, plan (.arr [.str "missing",.str name,.str path]) = .error e ∧ fatal e :=
  ⟨issue name path (Resolver.Patches.missing path),rfl,ArbReifyFailure.patch_fatal "NOTFOUND"⟩

theorem stale_fatal (name path : String) (expected : Option String) (actual : String)
    (stale : expected ≠ some actual) :
    ∃ e, verify name path expected actual = .error e ∧ fatal e := by
  refine ⟨issue name path (mismatch path),?_,ArbReifyFailure.patch_fatal "INTEGRITY"⟩
  simp [verify,stale]

theorem linked_fatal (name path : String) :
    ∃ e, plan (.arr [.str "reject",.str name,.str path]) = .error e ∧ fatal e ∧
      e.message = (linked name).message :=
  ⟨issue name path (linked name),rfl,ArbReifyFailure.patch_fatal "FAILED",rfl⟩

theorem cli_warning (name path reason : String) (cfg : Config.Layers) :
    ∃ first last,
      plan (.arr [.str "clear",.str name,.str path,.str reason]) = .ok (.arr [.str first,.str last]) ∧
      ignored cfg name path reason = Install.Command.warning cfg "patch" first ++
        Install.Command.warning cfg "patch" last :=
  ⟨reasonLine name path reason,unsynced name,rfl,rfl⟩

end Vnpm.Api.ArbReifyPatch
