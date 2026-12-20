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

end Vnpm.Install.BundlePayload
