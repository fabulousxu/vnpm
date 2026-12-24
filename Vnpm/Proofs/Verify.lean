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

theorem reject_iff (s : Scope) (req : Request) :
    check s = .error req ↔ s.violations.head? = some req := by
  unfold check
  split <;> simp_all

theorem refusal_iff (s : Scope) :
    (∃ req, check s = .error req) ↔
      ∃ req ∈ s.requests, s.exemption req = none ∧ s.valid req = false := by
  constructor
  · rintro ⟨req,h⟩
    exact ⟨req,rejected s req h⟩
  · rintro ⟨req,mem,active,bad⟩
    have invalid : req ∈ s.violations := by simp [Scope.violations,mem,active,bad]
    cases h : s.violations with
    | nil => simp [h] at invalid
    | cons r rs => exact ⟨r,(reject_iff s r).mpr (by simp [h])⟩

/-- File requests of active unbundled owners inside the project do
    not become exempt when package name and version happen to match. -/
theorem required_prod (s : Scope) (n : Node) (d : Dependency)
    (used : (s.tree.flagsAt n.location).extraneous = false)
    (live : n.location ∉ s.inert) (inside : "" ∈ n.search)
    (unbundled : Bundle.contains n d.name = false) (prod : d.kind = .prod)
    (e : Edge) (edge : edge? s.tree n.location d.name = some e)
    (regular : e.kind = .prod) :
    s.exemption ⟨n,d⟩ = none := by
  simp [Scope.exemption,used,live,inside,unbundled,prod,edge,regular,
    Kind.isOptional,Kind.isPeer,Settings.ignoreOptionalPeer]

theorem invalid_target (s : Scope) (n : Node) (d : Dependency) (e : Edge) (child : Node)
    (edge : edge? s.tree n.location d.name = some e)
    (found : resolve? s.tree n.location d.name = some child)
    (wrong : satisfies s.tree child e = false) :
    s.valid ⟨n,d⟩ = false := by
  simp [Scope.valid,edge,found,wrong]

theorem required_rejection (s : Scope) (n : Node) (d : Dependency) (e : Edge) (child : Node)
    (owner : n ∈ s.tree.all) (declared : d ∈ n.deps)
    (used : (s.tree.flagsAt n.location).extraneous = false)
    (live : n.location ∉ s.inert) (inside : "" ∈ n.search)
    (unbundled : Bundle.contains n d.name = false) (prod : d.kind = .prod)
    (edge : edge? s.tree n.location d.name = some e) (regular : e.kind = .prod)
    (found : resolve? s.tree n.location d.name = some child)
    (wrong : satisfies s.tree child e = false) :
    ∃ first, check s = .error first := by
  apply (refusal_iff s).mpr
  exact ⟨⟨n,d⟩,List.mem_flatMap.mpr ⟨n,owner,List.mem_map_of_mem declared⟩,
    required_prod s n d used live inside unbundled prod e edge regular,
    invalid_target s n d e child edge found wrong⟩

end Vnpm.Resolver.Verify
