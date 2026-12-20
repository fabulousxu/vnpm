import Vnpm.Graph.Overrides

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
