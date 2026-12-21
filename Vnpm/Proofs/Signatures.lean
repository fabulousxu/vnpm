import Vnpm.CLI.SignatureReport
import Vnpm.Proofs.AuditBulk

namespace Vnpm.Audit.Signatures

open Graph Package

theorem chosen (e : Edge) (spec : Spec.Result) (base : String) (n : Node) (f : Flags)
    (kinds : List String) (i : Info) (h : candidate e spec base n f kinds = some i) :
    i.location = n.location ∧ i.version = n.version ∧ i.registry = base ∧
    n.version ≠ "" ∧ n.workspace = false ∧ spec.registry = true ∧ omitted f kinds = false := by
  unfold candidate at h
  split at h
  next ok =>
    cases h
    simp [valid] at ok
    simp_all
  · contradiction

theorem scoping (s : Bulk.Scope) (e : Edge) (h : e ∈ edges s) :
    ∃ n ∈ s.tree.all, (s.allowed.isEmpty = true ∨ n.target ∈ s.allowed) ∧
      e ∈ s.tree.edgesOut n.location := by
  simpa [edges,and_assoc] using h

theorem locations (seen : Locations) (items : List Info) (loc : String) :
    loc ∈ (unique seen items).map Info.location ↔ loc ∈ items.map Info.location ∧ loc ∉ seen := by
  induction items generalizing seen with
  | nil => simp [unique]
  | cons x xs ih =>
    by_cases h : x.location ∈ seen
    · simp only [unique,Std.HashSet.contains_iff_mem.mpr h,ite_true,List.map_cons,List.mem_cons,ih]
      grind
    · have off : seen.contains x.location = false := by simpa using h
      simp only [unique,off,Bool.false_eq_true,ite_false,List.map_cons,List.mem_cons,ih,
        Std.HashSet.mem_insert,beq_iff_eq]
      grind

theorem once (seen : Locations) (items : List Info) :
    ((unique seen items).map Info.location).Nodup := by
  induction items generalizing seen with
  | nil => simp [unique]
  | cons x xs ih =>
    simp only [unique]
    split
    · exact ih _
    · exact List.nodup_cons.mpr ⟨by simp [locations],ih _⟩

theorem retained (seen : Locations) (items : List Info) :
    (unique seen items).Sublist items := by
  induction items generalizing seen with
  | nil => simp [unique]
  | cons x xs ih =>
    simp only [unique]
    split
    · exact (ih _).cons _
    · exact (ih _).cons_cons _

theorem inventory_once (s : Bulk.Scope) (registry : Option String → String) (out : Inventory)
    (h : inventory s registry = .ok out) :
    (out.items.map Info.location).Nodup ∧
      ∀ i ∈ out.items, ∃ edge ∈ edges s, ∃ src, source s registry edge = some src ∧
        src.package? = some i ∧ src.registry ∈ out.registries := by
  simp only [inventory] at h
  split at h
  · contradiction
  cases h
  refine ⟨once ..,?_⟩
  intro i hi
  obtain ⟨src,hs,chosen⟩ := List.mem_filterMap.mp ((retained ..).subset hi)
  obtain ⟨e,he,eq⟩ := List.mem_filterMap.mp hs
  refine ⟨e,he,src,eq,chosen,?_⟩
  exact (Bulk.distinct_member ..).mpr ⟨List.mem_map.mpr ⟨_,hs,rfl⟩,by simp⟩

theorem failure_separate (r : Checked) (err : Failure) (h : r.verdict = .error err) :
    r.invalid = true ∧ r.missing = false ∧ r.signed = false ∧ r.attested = false ∧
    r.details = none := by
  simp [Checked.invalid,Checked.missing,Checked.signed,Checked.attested,Checked.details,h,
    Except.toOption]

theorem evidence (r : Checked) (j : Json) (h : r.details = some j) :
    ∃ v, r.verdict = .ok v ∧ v.attestations.isSome = true := by
  cases he : r.verdict with
  | error => simp [Checked.details,he,Except.toOption] at h
  | ok v =>
    cases ha : v.attestations
    · simp [Checked.details,he,ha,Except.toOption] at h
    · simp [ha]

namespace Report

theorem ordered (items : List Checked) :
    (Collate.sortBy items (·.info.name)).Perm items := by
  unfold Collate.sortBy
  apply List.Perm.trans (List.Perm.map _ (List.mergeSort_perm _ _))
  simp [Function.comp_def]

theorem missing_member (r : Report) (x : Checked) :
    x ∈ r.missing ↔ x ∈ r.checked ∧ x.supported = true ∧
      ∃ v, x.verdict = .ok v ∧ v.signed = false := by
  rw [missing,(ordered _).mem_iff,List.mem_filter]
  cases h : x.verdict <;> simp [Checked.missing,h,Except.toOption]

theorem invalid_member (r : Report) (x : Checked) :
    x ∈ r.invalid ↔ x ∈ r.checked ∧ ∃ e, x.verdict = .error e := by
  rw [invalid,(ordered _).mem_iff,List.mem_filter]
  cases h : x.verdict <;> simp [Checked.invalid,h]

theorem displayed (r : Report) (j : Json) (mem : j ∈ r.verified) :
    ∃ x ∈ r.checked, ∃ v, x.verdict = .ok v ∧ v.attestations.isSome = true := by
  obtain ⟨x,h,hj⟩ := List.mem_filterMap.mp mem
  exact ⟨x,h,evidence x j hj⟩

theorem invalid_exit (r : Report) (x : Checked) (h : x ∈ r.checked)
    (err : Failure) (failed : x.verdict = .error err) : r.exitCode = 1 := by
  have mem := (invalid_member r x).mpr ⟨h,err,failed⟩
  simp [exitCode,List.ne_nil_of_mem mem]

theorem missing_exit (r : Report) (x : Checked) (h : x ∈ r.checked)
    (keys : x.supported = true) (v : Verified) (ok : x.verdict = .ok v)
    (missing : v.signed = false) : r.exitCode = 1 := by
  have mem := (missing_member r x).mpr ⟨h,keys,v,ok,missing⟩
  simp [exitCode,List.ne_nil_of_mem mem]

end Report
end Vnpm.Audit.Signatures
