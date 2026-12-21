import Vnpm.Install.BundlePayload
import Vnpm.Proofs.Materialize
import Vnpm.Proofs.ResolverRelations

namespace Vnpm.Install.BundlePayload

open Graph

theorem destination {owner : String} (c : Child owner) :
    owner ≠ "" ∧ c.node.location.startsWith (owner ++ "/node_modules/") = true ∧
    Materialize.writable c.node = true ∧ c.node.isLink = false := by
  have h := c.valid
  simp [allowed,String.isEmpty_iff] at h
  exact ⟨h.1.1.1.1.1.1.1,(by simpa using h.1.1.1.1.1.1.2),h.1.1.1.1.1.2,h.1.1.1.1.2⟩

theorem no_independent_source {owner : String} (c : Child owner) :
    c.node.resolved = "" ∧ c.node.integrity = "" ∧
    c.node.pkg.get? "_resolved" = none ∧ c.node.pkg.get? "_integrity" = none := by
  have h := c.valid
  simp [allowed,String.isEmpty_iff] at h
  exact ⟨h.1.1.1.2,h.1.1.2,h.1.2,h.2⟩

theorem not_fetched (i : Inventory) (p : Diff.Plan) (c : Diff.Change)
    (visit : c ∈ (actions i p).visits) : c.edit.node.location ∉ i.supplied := by
  exact (by simpa [independent] using (List.mem_filter.mp visit).2)

theorem not_replaced_separately (i : Inventory) (p : Diff.Plan) (c : Diff.Change)
    (edit : c ∈ (actions i p).changes) : c.edit.node.location ∉ i.supplied := by
  exact (by simpa [independent] using (Array.mem_filter.mp edit).2)

theorem not_retained (i : Inventory) (p : Diff.Plan) (loc : String)
    (retained : loc ∈ (actions i p).unchanged) : loc ∉ i.supplied := by
  simpa using (Array.mem_filter.mp retained).2

theorem regular_bin {m : Mounts} {loc : String} (absent : m[loc]? = none) (path : String) :
    binView m loc path = some path := by
  simp [binView,absent]

theorem mounted_bin {m : Mounts} {loc dest stage path observed : String}
    (mounted : m[loc]? = some (dest, stage)) (visible : binView m loc path = some observed) :
    path.startsWith (dest ++ "/node_modules/") = true ∧
    ∃ rel, BinLinks.safe rel = true ∧ observed = stage ++ "/" ++ rel := by
  simp [binView,mounted,guard] at visible
  split at visible <;> simp [failure] at visible
  split at visible <;> simp at visible
  exact ⟨by simp; assumption, _, by assumption, visible.symm⟩

theorem bound_only {i : Inventory} {p : Diff.Plan} {n : Node}
    (queued : n ∈ buildOnly i p) :
    n.location ∈ i.supplied ∧ n.location ∉ p.ignored ∧
    ∃ c ∈ p.changes, ∃ old, c.edit = .change old n := by
  obtain ⟨c,member,hit⟩ := List.mem_filterMap.mp queued
  cases h : c.edit with
  | change old desired =>
    simp [h,guard] at hit
    split at hit <;> simp [failure] at hit
    split at hit <;> simp at hit
    subst desired
    exact ⟨by assumption, by assumption, c, by simpa using member, old, h⟩
  | _ => simp [h] at hit

end Vnpm.Install.BundlePayload
