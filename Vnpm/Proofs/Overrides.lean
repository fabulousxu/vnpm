import Vnpm.Graph.Overrides
import Vnpm.Proofs.OverrideSet

namespace Vnpm.Graph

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
