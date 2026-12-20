import Vnpm.Resolver.Verify

namespace Vnpm.Resolver.Verify

open Graph

theorem checked_scope (s : Scope) (c : Checked) (ok : check s = .ok c) : c.scope = s := by
  unfold check at ok
  split at ok
  · cases ok
    rfl
  · contradiction

theorem mandatory_valid (c : Checked) (req : Request) (declared : req ∈ c.scope.requests)
    (active : c.scope.exemption req = none) : c.scope.valid req = true := by
  have empty := c.passed
  cases h : c.scope.valid req
  · have violation : req ∈ c.scope.violations := by
      simp [Scope.violations, declared, active, h]
    simp [empty] at violation
  · rfl

theorem resolved (c : Checked) (node : Node) (d : Dependency) (owner : node ∈ c.scope.tree.all)
    (declared : d ∈ node.deps) (active : c.scope.exemption ⟨node,d⟩ = none) :
    let t := c.scope.tree
    ∃ e n, edge? t node.location d.name = some e ∧ resolve? t node.location d.name = some n ∧
      e.toDependency = d ∧ e.src = node.location ∧ e.dest = some n.location ∧
      e.problem = none ∧ n.error = none ∧ n.location ∉ c.scope.inert ∧ satisfies t n e = true := by
  have valid := mandatory_valid c ⟨node,d⟩
    (List.mem_flatMap.mpr ⟨node, owner, List.mem_map_of_mem declared⟩) active
  dsimp only [Scope.valid] at valid
  dsimp only
  split at valid
  · rename_i e n he hn
    exact ⟨e, n, he, hn, by simpa [and_assoc] using valid⟩
  · contradiction

theorem rejected (s : Scope) (req : Request) (bad : check s = .error req) :
    req ∈ s.requests ∧ s.exemption req = none ∧ s.valid req = false := by
  unfold check at bad
  split at bad
  · contradiction
  · rename_i x xs h
    cases bad
    have mem : req ∈ s.violations := by simp [h]
    simpa [Scope.violations] using mem

end Vnpm.Resolver.Verify
