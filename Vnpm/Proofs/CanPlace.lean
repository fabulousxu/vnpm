import Vnpm.Resolver.CanPlace

namespace Vnpm.Resolver

open Graph

theorem conflicts_exact (r : Trial) (child : Decision) :
    child ∈ r.conflicts ↔ child ∈ r.children ∧ child.result = .conflict := by
  unfold Trial.conflicts
  rw [(List.mergeSort_perm _ _).mem_iff]
  simp
  intro _
  cases child.result <;> decide

theorem peer_owner_rejected (ctx : Context) (a : Attempt) (parent : Node) (e : Edge)
    (target : ctx.tree.node? a.target = some parent)
    (declares : edge? ctx.tree a.target a.edge.name = some e)
    (nested : parent.isTop = false) (isPeer : e.kind.isPeer = true) (healthy : a.dep.error = none) :
    ctx.step a = .ok (.done .conflict) := by
  simp [Context.step, target, healthy, declares, nested, isPeer, pure, Except.pure]

theorem empty_shadow_rejected (ctx : Context) (a : Attempt) (parent : Node)
    (target : ctx.tree.node? a.target = some parent)
    (empty : child? ctx.tree a.target a.edge.name = none)
    (healthy : a.dep.error = none) (conflict : ctx.shadowed a = true) :
    ctx.step a = .ok (.done .conflict) := by
  simp [Context.step, target, empty, healthy, conflict, pure, Except.pure]
  split <;> simp

theorem shadow_witness (ctx : Context) (a : Attempt) (hit : ctx.shadowed a = true) :
    a.target ≠ ctx.entry.src ∧ ∃ other, resolve? ctx.tree a.target a.edge.name = some other ∧
      ∃ e ∈ ctx.tree.edgesIn other.location, e.problem = none ∧
        descendant ctx.tree e.src a.target = true ∧ satisfies ctx.tree a.dep e = false := by
  unfold Context.shadowed at hit
  cases h : resolve? ctx.tree a.target a.edge.name <;> simp [h] at hit ⊢
  split at hit <;> simp_all [and_assoc]

theorem error_candidate (ctx : Context) (a : Attempt) (parent : Node)
    (target : ctx.tree.node? a.target = some parent) (bad : a.dep.error.isSome = true) :
    ctx.step a = .ok (.done (if (child? ctx.tree a.target a.edge.name).isSome then .replace else .ok)) := by
  simp [Context.step, target, bad, pure, Except.pure]

end Vnpm.Resolver
