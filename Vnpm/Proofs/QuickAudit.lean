import Vnpm.Install.QuickAudit
import Vnpm.Proofs.AuditReport

namespace Vnpm.Install.QuickAudit

open Config Graph Audit

theorem no_preview (cfg : Layers) (cmd : String) (present oneOff : Bool) :
    enabled cfg cmd present true oneOff = false := by simp [enabled]

theorem explicit_off (cfg : Layers) (cmd : String) (h : cmd ≠ "audit")
    (off : cfg.flag "audit" = false) (present dry oneOff : Bool) :
    enabled cfg cmd present dry oneOff = false := by simp [enabled,allowed,h,off]

theorem implicit_update (cfg : Layers) (cmd : String) (h : cmd = "init" ∨ cmd = "version")
    (present dry : Bool) : enabled cfg cmd present dry false = false := by
  rcases h with rfl|rfl <;> simp (config := {decide := true}) [enabled,allowed]

theorem global_default (cfg : Layers) (h : cfg.isGlobal = true)
    (a : explicit cfg "audit" = false) (present : Bool) :
    enabled cfg "install" present false false = false := by
  simp (config := {decide := true}) [enabled,allowed,h,a]

theorem forced_check (cfg : Layers) (present oneOff : Bool) :
    enabled cfg "audit" present false oneOff = true := by simp [enabled,allowed]

theorem install_status (report : Option Report) (level : String) :
    exit false report level = 0 := rfl

theorem repair_status (r : Report) (level : String) :
    exit true (some r) level = 1 ↔
      ∃ f ∈ r.findings, Severity.threshold level ≤ f.severity.rank :=
  Report.threshold

theorem retain_causes (t : Tree) (r : Report) : (inventory t r).findings = r.findings := rfl

theorem counted (t : Tree) (r : Report) (s : Output.Summary) :
    (count s t (some r)).audited = (inventory t r).flags.length := by
  simp [count,inventory]

theorem unavailable (t : Tree) (s : Output.Summary) : (count s t none).audited = 0 := by
  simp [count]

theorem no_finding_data (s : Output.Summary) (r : Report) :
    json s false (some r) [] = s.json.set "audit" r.metadata := by rfl

theorem repair_details (s : Output.Summary) (r : Report) :
    json s true (some r) [] = s.json.set "audit" r.json := by rfl

end Vnpm.Install.QuickAudit
