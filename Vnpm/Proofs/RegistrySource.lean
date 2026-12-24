import Vnpm.Install.RegistrySource

namespace Vnpm.Install.RegistrySource

open Graph Registry Registry.Address Package

theorem origin_and_path (reg u : URL) (rest : List URL) (approved : mediated (reg :: rest) u = true) :
    reg.scheme = u.scheme ∧ reg.host = u.host ∧ u.path.startsWith (directory reg) := by
  simp [mediated, covers, sameOrigin] at approved ⊢
  exact ⟨approved.1.1.1, approved.1.1.2, approved.1.2⟩

theorem no_mixed_registries (reg u other : URL) (rest : List URL)
    (approved : mediated (reg :: rest) u = true) (included : other ∈ rest) :
    sameOrigin reg other = true ∧ directory reg = directory other := by
  simp only [mediated, Bool.and_eq_true] at approved
  have h := List.all_eq_true.mp approved.2 other included
  simpa [agrees] using h

theorem empty_rejected (u : URL) : mediated [] u = false := rfl

theorem root_ready_iff (t : Tree) (n : Node) :
    atRoot t n = true ↔ ∃ loc root, n.parent = some loc ∧ t.node? loc = some root ∧ root.location = "" := by
  cases parent : n.parent with
  | none => simp [atRoot, parent]
  | some loc =>
    cases root : t.node? loc <;> simp [atRoot, parent, root, Node.isRoot, String.isEmpty_iff]

theorem forced_queue (t : Tree) (p : Diff.Plan) :
    queue t p true = p.visits.filterMap (·.edit.desired?) := by rfl

theorem queue_groups (t : Tree) (p : Diff.Plan) :
    queue t p = (p.visits.filterMap (·.edit.desired?)).filter (atRoot t) ++
      (p.visits.filterMap (·.edit.desired?)).filter (fun n => !atRoot t n) := by
  simp [queue, List.partition_eq_filter_filter, Function.comp_def]

theorem queue_preserves_requests (t : Tree) (p : Diff.Plan) :
    (queue t p).Perm (p.visits.filterMap (·.edit.desired?)) := by
  rw [queue_groups]
  exact List.filter_append_perm ..

theorem all_requests (t : Tree) (p : Diff.Plan) (force : Bool) (n : Node) :
    n ∈ queue t p force ↔ ∃ c ∈ p.visits, c.edit.desired? = some n := by
  cases force
  · rw [(queue_preserves_requests t p).mem_iff, List.mem_filterMap]
  · rw [forced_queue, List.mem_filterMap]

theorem root_sequence (t : Tree) (p : Diff.Plan) (force : Bool) :
    (queue t p force).filter (atRoot t) = (p.visits.filterMap (·.edit.desired?)).filter (atRoot t) := by
  cases force
  · rw [queue_groups, List.filter_append]
    simp [List.filter_filter]
  · rfl

theorem nested_sequence (t : Tree) (p : Diff.Plan) (force : Bool) :
    (queue t p force).filter (fun n => !atRoot t n) =
      (p.visits.filterMap (·.edit.desired?)).filter (fun n => !atRoot t n) := by
  cases force
  · rw [queue_groups, List.filter_append]
    simp [List.filter_filter]
  · rfl

theorem unknown_source (t : Tree) (n : Node) (pick : String → String) (u : URL)
    (unknown : selected t n = none) : authorized t n pick u = false := by
  simp [authorized, unknown]

theorem exemption_exact (cfg : Config.Layers) (u : URL) (spec : Spec.Result) (approved direct : Bool)
    (blocked : SourcePolicy.check cfg spec direct ≠ none)
    (permitted : denial cfg u spec approved direct = none) :
    approved = true ∧ spec.type = "remote" ∧ spec.fetch? = some u.format := by
  unfold denial at permitted
  split at permitted
  · rename_i condition
    simpa [and_assoc] using condition
  · contradiction

end Vnpm.Install.RegistrySource
