import Vnpm.Graph.Overrides
import Vnpm.Proofs.OverrideSet

namespace Vnpm.Graph

theorem Overrides.selected_spec_iff (r : OverrideSet.Rule) (value : String) :
    selectedSpec (some r) = .ok value ↔ r.value = .str value := by
  cases h : r.value <;> simp [selectedSpec,h]

theorem Overrides.non_string_error (r : OverrideSet.Rule) :
    selectedSpec (some r) = .error ⟨"", "this.overrides.value.startsWith is not a function"⟩ ↔
      r.value.string? = none := by
  cases h : r.value <;> simp [selectedSpec,h,Json.string?]

private theorem resolved_reference (root pkg : Json) (d : Dependency) (value spec : String)
    (ref : value.startsWith "$" = true)
    (selected : (Overrides.reference root (value.drop 1).toString <|>
      Overrides.reference pkg (value.drop 1).toString) = some spec) :
    Overrides.effective root pkg d value = .ok spec := by
  have nonempty : value ≠ "" := by intro eq; subst value; contradiction
  have notStar : value ≠ "*" := by
    intro eq
    subst value
    obtain ⟨tail, eq⟩ := String.startsWith_string_iff.mp ref
    have := congrArg List.head? eq
    exact (by decide : (some '*' : Option Char) ≠ some '$') this.symm
  simp only [Option.orElse_eq_orElse, Option.orElse_eq_or, String.Slice.toString_eq] at selected
  simp [Overrides.effective, ref, String.isEmpty_iff, nonempty, notStar, selected,
    pure, Except.pure]

/-- Distinct specs can govern the parent and the peer in the same
    virtual tree, even for the same override and dependency name. -/
theorem Overrides.virtual_specs (project source pkg : Json) (d : Dependency)
    (value outer inner : String) (ref : value.startsWith "$" = true)
    (parent : reference project (value.drop 1).toString = some outer)
    (child : reference source (value.drop 1).toString = some inner) :
    effective (referencePackage project (some source) true) source d value = .ok outer ∧
    effective (referencePackage project (some source) false) pkg d value = .ok inner := by
  constructor
  · apply resolved_reference _ _ _ _ _ ref
    simp only [referencePackage, ite_true, parent]
    rfl
  · apply resolved_reference _ _ _ _ _ ref
    simp only [referencePackage, Bool.false_eq_true, ite_false, Option.getD_some, child]
    rfl

theorem Overrides.virtual_fallback (project source pkg : Json) (d : Dependency)
    (value spec : String) (ref : value.startsWith "$" = true)
    (missing : reference source (value.drop 1).toString = none)
    (present : reference pkg (value.drop 1).toString = some spec) :
    effective (referencePackage project (some source) false) pkg d value = .ok spec := by
  apply resolved_reference _ _ _ _ _ ref
  simp only [referencePackage, Bool.false_eq_true, ite_false, Option.getD_some, missing, present]
  rfl

theorem Overrides.protect_direct (d : Dependency) (spec : String) (h : ¬spec.startsWith "$")
    (conflict : d.rawSpec ≠ spec) :
    ∃ err, protect true d spec = .error err ∧ err.code = "EOVERRIDE" := by
  simp [protect, conflict, h]

theorem Overrides.retain_raw (direct : Bool) (before after : Dependency) (spec : String)
    (h : protect direct before spec = .ok after) :
    after.rawSpec = before.rawSpec ∧ after.name = before.name ∧ after.kind = before.kind := by
  unfold protect at h
  split at h
  · cases h
    simp
  · split at h
    · contradiction
    · cases h
      simp [Dependency.rawSpec]

theorem Walk.Queue.push_fresh (q : Queue) (loc : String)
    (h : q.visited.contains loc = false) :
    (q.push loc).pending = loc :: q.pending ∧ loc ∈ (q.push loc).visited := by
  simp [push, h]

theorem Walk.Queue.no_duplicate (q : Queue) (loc : String) (h : loc ∈ q.visited) :
    q.push loc = q := by
  simp [push, h]

end Vnpm.Graph

namespace Vnpm.Graph

theorem Overrides.conflict_retains_context (table : OverrideSet.Table) (p q : OverrideSet.Path)
    (bad : table.conflict p q = true) : combine table (some p) q = p := by
  simp [combine, (OverrideSet.conflict_iff table p q).mpr bad]

theorem Dependency.bundle_unmodified (d : Dependency) (o : Origin) (c : Candidate) (selector : String) :
    d.constrained o c (some selector) true = {d with spec := d.rawSpec}.validate o c := by
  simp [constrained]

theorem Dependency.qualified_iff (d : Dependency) (o : Origin) (c : Candidate) (selector : String)
    (changed : d.rawSpec ≠ d.spec) :
    (d.constrained o c (some selector) false).valid = true ↔
      (d.validate o c).valid = true ∨
      ({d with spec := d.rawSpec}.validate o c).valid = true ∧
      ({d with spec := selector}.validate o c).valid = false := by
  cases h : (d.validate o c).valid <;>
    cases hr : ({d with spec := d.rawSpec}.validate o c).valid <;>
    simp [constrained, h, hr, changed]

end Vnpm.Graph
