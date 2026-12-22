import Vnpm.Api.ArbNesting
import Vnpm.Proofs.ResolverRelations

namespace Vnpm.Api.ArbNesting
open Graph Resolver Resolver.Nesting

theorem key_unique (a b : Field) (eq : key a = key b) : a = b := by
  cases a <;> cases b <;> simp [key] at eq ⊢

/-- Relate the host program over property names to the predicate used
    by the installer, for any sequence of observed truth values. -/
theorem same_decision (read : String → Bool) :
    program.any (fun row => read row.1 == row.2) = accepts (fun f => read (key f)) := by
  simp [program, accepts, List.any_map, Function.comp_def]

theorem skipped_iff (read : Field → Bool) :
    accepts read = false ↔ read .project = false ∧ read .parent = true ∧
      read .globalTop = false ∧ read .peer = true := by
  simp [accepts, rules]

theorem accepted_iff (read : Field → Bool) :
    accepts read = true ↔ read .project = true ∨ read .parent = false ∨
      read .globalTop = true ∨ read .peer = false := by
  simp [accepts, rules]

theorem peer_unread (a b : Field → Bool)
    (p : a .project = b .project) (q : a .parent = b .parent)
    (r : a .globalTop = b .globalTop)
    (stop : a .project = true ∨ a .parent = false ∨ a .globalTop = true) :
    accepts a = true ∧ accepts b = true := by
  rw [accepted_iff, accepted_iff, ← p, ← q, ← r]
  grind

theorem skip_live (t : Tree) (name loc : String) (n : Node)
    (present : t.node? loc = some n) (skip : nestable t name loc = false) :
    n.isRoot = false ∧ n.resolveParent.isSome = true ∧ n.globalTop = false ∧
      ∃ e, edge? t loc name = some e ∧ e.kind.isPeer = true := by
  simp only [nestable, present, Option.any_some, skipped_iff] at skip
  refine ⟨skip.1,skip.2.1,skip.2.2.1,?_⟩
  cases h : edge? t loc name <;> simpa [field, h] using skip.2.2.2

/-- Earlier known nodes in the actual resolution ancestry must all be
    peer owners with resolution parents. The first accepted node, unlike
    a missing or stale ancestry entry, always exists in the inventory. -/
theorem deepest_boundary (t : Tree) (start name loc : String) (ok : deepest? t start name = some loc) :
    (∃ n, t.node? loc = some n ∧ (n.isRoot = true ∨ n.resolveParent.isSome = false ∨
      n.globalTop = true ∨ (edge? t loc name).any (·.kind.isPeer) = false)) ∧
    ∃ n before after, t.node? start = some n ∧ n.search = before ++ loc :: after ∧
      ∀ p ∈ before, ∀ node, t.node? p = some node → node.isRoot = false ∧
        node.resolveParent.isSome = true ∧ node.globalTop = false ∧
        ∃ e, edge? t p name = some e ∧ e.kind.isPeer = true := by
  obtain ⟨pass,n,pre,post,hs,order,prior⟩ := deepest_first t start name loc ok
  refine ⟨?_,n,pre,post,hs,order,fun p hp node found => skip_live t name p node found (prior p hp)⟩
  cases found : t.node? loc with
  | none => simp [nestable, found] at pass
  | some chosen =>
    refine ⟨chosen,rfl,?_⟩
    exact (accepted_iff _).mp (by simpa [nestable,found] using pass :
      accepts (field t name loc chosen) = true)

end Vnpm.Api.ArbNesting
