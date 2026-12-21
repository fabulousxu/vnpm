import Vnpm.Proofs.TreeAudit
import Vnpm.Proofs.AuditRepair

namespace Vnpm.Arborist.Plan

theorem fix_request (v : Json) :
    fix v = true ↔ v = .bool true ∨
      ∃ xs, v = .arr xs ∧ xs ≠ [] ∧ ∀ x ∈ xs, x = .bool true := by
  simp [fix, only_true, all_true]

theorem fix_veto (xs : List Json) (no : .bool false ∈ xs) : fix (.arr xs) = false := by
  rw [← Bool.not_eq_true,fix_request]
  simp
  intro _
  exact ⟨_, no, by simp⟩

end Vnpm.Arborist.Plan

namespace Vnpm.Runtime.TreeAudit

open Vnpm.Audit

theorem fresh_only (ideal : Graph.Tree) (before after : Analysis) :
    display false ideal before after = after.items := by rfl

theorem preview_provenance (ideal : Graph.Tree) (before after : Analysis) (e : Evidence)
    (inReport : e ∈ display true ideal before after) :
    ∃ orig ∈ before.items, e.name = orig.name ∧ e.reasons = orig.reasons ∧ e.tops = orig.tops ∧
      e.nodes = orig.nodes.map (detached ideal) := by
  obtain ⟨original,mem,h⟩ := List.mem_map.mp inReport
  subst e
  exact ⟨original,mem,rfl,rfl,rfl,rfl⟩

theorem attached (ideal : Graph.Tree) (n : Graph.Node) (loc : (detached ideal n).location ≠ "") :
    detached ideal n = n ∧ ∃ v, ideal.node? n.location = some v ∧
      v.packageName = n.packageName ∧ v.version = n.version := by
  unfold detached at *
  split at loc
  next live =>
    rw [ite_eq_left live]
    simpa [Repair.live,Option.any_eq_true] using live
  exact False.elim (loc rfl)

theorem replaced (ideal : Graph.Tree) (n v : Graph.Node)
    (atPath : ideal.node? n.location = some v) (changed : n.version ≠ v.version) :
    (detached ideal n).location = "" := by
  simp [detached,Repair.live,atPath,Ne.symm changed]

variable (job : Reify.Context) (result : Review) (plan : Repair.Plan)

theorem permission_preserved : (configure job result plan).access = job.access := rfl

theorem restrict_solver :
    (configure job result plan).session.avoid = plan.avoid ∧
    (configure job result plan).settings.vulnerable = result.analysis.vulnerable ∧
    (configure job result plan).audited = some result.scope.tree := ⟨rfl,rfl,rfl⟩

theorem forced (ok : Repair.plan job.cfg result.scope.tree result.analysis = .ok plan)
    (edit : Resolver.Replacement) (h : edit ∈ (configure job result plan).settings.replacements) :
    job.cfg.read .cli "force" = some (.flag true) ∧
    Repair.owned result.scope.tree edit.location edit.name = true ∧
    ∃ e ∈ result.analysis.items, edit.location ∈ e.tops ∧ Repair.provided e edit.name edit.version = true ∧
      ∃ major, e.fix = .force edit.name edit.version major :=
  Repair.declared _ _ _ _ ok edit h

theorem second_veto (t : TreeReify.Trace) (latest : IO.Ref Analysis) (off : job.cfg.flag "audit" = false) :
    (repairObserver t plan (configure job result plan) latest).audit.enabled = false := off

end Vnpm.Runtime.TreeAudit
