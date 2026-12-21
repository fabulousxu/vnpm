import Vnpm.Proofs.TreeRepair

namespace Vnpm.Runtime.TreeAudit

open Vnpm.Arborist Audit

theorem checkScope_iff (s : Bulk.Scope) (xs ys : Json.Fields) :
    checkScope s xs = .ok ys ↔ inScope (Bulk.index s) xs = true ∧ ys = xs := by
  unfold checkScope
  split <;> simp_all
  exact eq_comm

theorem verified_iff (s : Bulk.Scope) (body : Json) (xs : Json.Fields) :
    verify s body = .ok xs ↔
    AuditReport.entries body = .ok xs ∧ inScope (Bulk.index s) xs = true := by
  cases h : AuditReport.entries body with
  | error => simp [verify,h,Except.mapError,bind,Except.bind]
  | ok ys =>
    simp only [verify,h,Except.mapError,bind,Except.bind,checkScope_iff,Except.ok.injEq]
    grind

theorem response_source (s : Bulk.Scope) (body : Json) (xs : Json.Fields)
    (ok : verify s body = .ok xs) (name : String) (item : Json) (mem : (name,item) ∈ xs) :
    name ∈ Bulk.index s :=
  only_inventory _ _ ((verified_iff _ _ _).mp ok).2 name item mem

theorem reject_unknown (s : Bulk.Scope) (body : Json) (xs : Json.Fields)
    (read : AuditReport.entries body = .ok xs) (name : String) (item : Json)
    (mem : (name,item) ∈ xs) (foreignName : name ∉ Bulk.index s) :
    ∀ fields, verify s body ≠ .ok fields := by
  intro fields h
  have data := ((verified_iff _ _ _).mp h).1
  rw [read] at data
  cases data
  exact foreignName (response_source _ _ _ h name item mem)

theorem observer_verifies (t : TreeReify.Trace) (p : Repair.Plan)
    (job : Reify.Context) (latest : IO.Ref Analysis) :
    (repairObserver t p job latest).audit.verify = some verify := rfl

end Vnpm.Runtime.TreeAudit

namespace Vnpm.Runtime.InstallAudit

theorem pending_error (current : Check) (err : CLI.Result) (notes : String) :
    rejection (some (some (.error err),notes)) current = some err := rfl

theorem immediate_error (err : CLI.Result) :
    rejection none (some (.error err)) = some err := rfl

theorem reject_iff (pending : Option Output) (current : Check) (err : CLI.Result) :
    rejection pending current = some err ↔
      ((pending.map Prod.fst).getD current) = some (.error err) := by
  unfold rejection
  split <;> simp_all

end Vnpm.Runtime.InstallAudit
