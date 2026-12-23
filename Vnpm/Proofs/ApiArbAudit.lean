import Vnpm.Api.ArbAudit

namespace Vnpm.Api.ArbAudit
open Arborist

theorem blocked_iff (mode : Bool) :
    start mode = .null ↔ AuditReport.checkGlobal mode = none := by
  cases mode <;> simp [start,AuditReport.checkGlobal]

theorem blocked_code (mode : Bool) (problem : Graph.Error)
    (h : AuditReport.checkGlobal mode = some problem) :
    plan (.arr [.str "start",.bool mode]) =
      .ok (.obj [("code",.str problem.code),("message",.str problem.message)]) := by
  simp only [plan,start,h]

theorem no_lock : plan (.arr [.str "load",.bool true]) =
    .ok (.arr [.str "actual",.str "ideal"]) := by
  rfl

theorem lock_only (mode : Bool) :
    .virtual ∈ loads mode ↔ .actual ∉ loads mode := by
  cases mode <;> simp [loads]

theorem ideal_requires_actual (mode : Bool) (h : .ideal ∈ loads mode) :
    loads mode = [.actual,.ideal] := by
  cases mode <;> simp_all [loads]

theorem include_iff (named disabled : Bool) :
    .include ∈ filters named disabled ↔ named = true := by
  cases named <;> cases disabled <;> simp [filters]

theorem exclusion_last (named disabled : Bool) :
    (filters named disabled).getLast? = some .exclude ↔ disabled = true := by
  cases named <;> cases disabled <;> simp [filters]

theorem both_filters : plan (.arr [.str "filter",.bool true,.bool true]) =
    .ok (.arr [.str "include",.str "exclude"]) := by
  rfl

/-- The effective filter agrees with CLI selection once all callbacks
    complete. The API still observes the preceding include call. -/
theorem cli_scope (tree : Graph.Tree) (members : List String) (cfg : Config.Layers) :
    (match (filters (!members.isEmpty) (cfg.get "workspaces" == some (.flag false))).getLast? with
      | some .exclude => Graph.Selection.withoutWorkspaces tree
      | some .include => Graph.Selection.workspaces tree members (cfg.flag "include-workspace-root")
      | none => .ok {}) = Audit.Bulk.filterSet tree members cfg := by
  unfold Audit.Bulk.filterSet
  cases cfg.get "workspaces" == some (.flag false) <;>
    cases members <;> simp [filters]
  rfl

/-- A Boolean method argument and a single Boolean CLI flag agree.
    Repeated CLI switches have their own combination rule. -/
theorem cli_fix (fix : Bool) :
    plan (.arr [.str "result",.bool fix]) =
      .ok (.str (if Plan.fix (.bool fix) then "reify" else "report")) := by
  cases fix <;> rfl

theorem result_iff (fix : Bool) :
    result fix = "reify" ↔ fix = true := by
  cases fix <;> simp [result]

theorem reject_missing (stage : String) :
    plan (.arr [.str stage]) = .error invalid := by
  unfold plan
  split <;> simp_all

end Vnpm.Api.ArbAudit
