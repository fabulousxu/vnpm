import Vnpm.Install.Materialize

namespace Vnpm.Install.Materialize

open Graph

theorem dependency_destination (task : Task) :
    ∃ owner, task.edit.node.parent = some owner ∧
      task.location = Location.dependency owner task.edit.node.name := by
  have h := task.safe
  simp [writable, Option.any] at h
  cases hp : task.edit.node.parent with
  | none => simp [hp] at h
  | some owner =>
    refine ⟨owner, rfl, ?_⟩
    simp [hp] at h
    exact h.1.1.1

theorem bounded_path (task : Task) (part : String) (mem : part ∈ task.location.splitOn "/") :
    part ≠ ".." ∧ part ≠ "." ∧ part ≠ "" := by
  have h := task.safe
  simp only [writable, Archive.safePath, Bool.and_eq_true] at h
  have safe := List.all_eq_true.mp h.1.1.2.2 part mem
  simp [Archive.safePart] at safe
  grind

theorem top_protected (n : Node) (top : n.parent = none) : writable n = false := by
  simp [writable, top]

theorem explicit_filter_preserves_store (cfg : Config.Layers) (c : Resolver.Requests.Change)
    (selected : c.workspaces ≠ []) : cleanStore cfg c = false := by
  simp [cleanStore, selected]

end Vnpm.Install.Materialize
