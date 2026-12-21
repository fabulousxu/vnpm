import Vnpm.Runtime.Reify
import Vnpm.Proofs.AuditRepair

namespace Vnpm.Runtime.Reify

open Graph

variable (v t : Tree) (k : String) (n : Node) (f : Flags)

theorem preserve_reachability :
    (priorLabel v n f).extraneous = f.extraneous := by
  unfold priorLabel
  split <;> try rfl
  split <;> rfl

theorem from_same_node (h : priorLabel v n f ≠ f) :
    ∃ old, v.node? n.location = some old ∧ old.packageName = n.packageName ∧
      old.version = n.version ∧ old.link = n.link ∧ old.integrity = n.integrity ∧
      priorLabel v n f = {v.flagsAt n.location with extraneous := f.extraneous} := by
  cases ho : v.node? n.location with
  | none => simp [priorLabel,ho] at h
  | some old =>
    simp only [priorLabel,ho] at h
    split at h
    next check =>
      have fields := check
      simp only [Bool.and_eq_true,beq_iff_eq] at fields
      exact ⟨old,rfl,fields.1.1.1,fields.1.1.2,fields.1.2,fields.2,by simp only [priorLabel,ho,ite_eq_left check]⟩
    next => contradiction

theorem unchanged_nodes (before : Option Tree) (source : IdealInput.Source) (change : Bool) :
    (auditLabels before source change t).toIndex = t.toIndex ∧
    (auditLabels before source change t).outgoing = t.outgoing ∧
    (auditLabels before source change t).incoming = t.incoming := by
  cases before
  · exact ⟨rfl,rfl,rfl⟩
  simp only [auditLabels]
  split <;> exact ⟨rfl,rfl,rfl⟩

theorem label_at_node (same : v.opts.root = t.opts.root) (node : t.node? k = some n) :
    (auditLabels (some v) .virtual false t).flagsAt k = priorLabel v n (t.flagsAt k) := by
  simp [Tree.node?] at node
  simp [auditLabels, same, Tree.flagsAt, node]

theorem audited_reachability (before : Option Tree) (source : IdealInput.Source) (change : Bool)
    (node : t.node? k = some n) :
    ((auditLabels before source change t).flagsAt k).extraneous = (t.flagsAt k).extraneous := by
  cases before with
  | none => rfl
  | some v =>
    by_cases h : source = .virtual ∧ change = false ∧ v.opts.root = t.opts.root
    · obtain ⟨rfl,rfl,root⟩ := h
      rw [label_at_node v t k n root node, preserve_reachability]
    · simp [auditLabels, and_assoc, h]

theorem fresh_result (ctx : Context) (sol : Resolve.Solution)
    (mutated : sol.result.changed = true) : metadataTree ctx sol t = t := by
  cases h : ctx.audited <;> simp [metadataTree, auditLabels,h,mutated]

theorem ordinary_result (ctx : Context) (sol : Resolve.Solution)
    (ordinary : ctx.audited = none) : metadataTree ctx sol t = t := by
  simp [metadataTree, auditLabels,ordinary]

end Vnpm.Runtime.Reify

namespace Vnpm.Audit.Repair

open Graph

theorem refuses_new_dependency (t : Tree) (e : Evidence) (loc name version : String)
    (major : Option Bool) (fix : e.fix = .force name version major)
    (absent : ∀ edge ∈ t.edgesOut loc, edge.name ≠ name) :
    ∃ message, replacement t e loc = .error message := by
  have no : owned t loc name = false := by
    rw [← Bool.not_eq_true,eligible]
    rintro ⟨_,edge,mem,same,_⟩
    exact absent edge mem same
  simp [replacement,fix,no]

theorem refuses_mismatch (t : Tree) (e : Evidence) (loc name version : String)
    (major : Option Bool) (fix : e.fix = .force name version major)
    (bad : e.name ≠ name ∨ ((e.pack.get "versions").get version).text "name" ≠ name ∨
      ((e.pack.get "versions").get version).text "version" ≠ version) :
    ∃ message, replacement t e loc = .error message := by
  have no : provided e name version = false := by
    rw [← Bool.not_eq_true]
    intro ok
    obtain ⟨rfl,_,_,same,ver⟩ := matching e name version ok
    simp [same,ver] at bad
  simp [replacement,fix,no]

end Vnpm.Audit.Repair
