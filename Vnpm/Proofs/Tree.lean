import Vnpm.Graph.Tree
import Vnpm.Proofs.Location

namespace Vnpm.Graph

theorem Index.bind_exists (idx : Index) (src : Node) (d : Dependency) (loc : String)
    (h : (idx.bind src d).dest = some loc) : ∃ child, idx.nodes[loc]? = some child := by
  unfold bind at h
  cases he : idx.resolve src d with
  | none => simp [he] at h
  | some pair =>
    obtain ⟨pos, child⟩ := pair
    simp [he] at h
    subst pos
    exact ⟨child, (Location.first_sound he).1⟩

theorem Index.unresolved_iff (idx : Index) (src : Node) (d : Dependency) :
    (idx.bind src d).dest = none ↔
      ∀ pos ∈ idx.candidates src d, idx.nodes[pos]? = none := by
  rw [← Location.first_none (lookup := fun pos => idx.nodes[pos]?)]
  change _ ↔ idx.resolve src d = none
  cases he : idx.resolve src d <;> simp [bind, he]

theorem Tree.outgoing_at (idx : Index) (loc : String) (n : Node) (h : idx.nodes[loc]? = some n) :
    (connect idx).edgesOut loc = n.deps.map (idx.bind n) := by
  simp [edgesOut, connect, Std.HashMap.getElem?_map, h]

theorem Tree.edge_exists (idx : Index) (loc : String) (n : Node) (h : idx.nodes[loc]? = some n)
    (d : Dependency) (hd : d ∈ n.deps) :
    ∃ e ∈ (connect idx).edgesOut loc, e.toDependency = d := by
  rw [outgoing_at idx loc n h]
  refine ⟨idx.bind n d, List.mem_map_of_mem hd, ?_⟩
  unfold Index.bind
  split <;> rfl

theorem Tree.resolved_exists (idx : Index) (loc target : String) (e : Edge)
    (he : e ∈ (connect idx).edgesOut loc) (ht : e.dest = some target) :
    ∃ n, (connect idx).node? target = some n := by
  cases h : idx.nodes[loc]? with
  | none => simp [edgesOut, connect, Std.HashMap.getElem?_map, h] at he
  | some n =>
    rw [outgoing_at idx loc n h] at he
    obtain ⟨d, _, rfl⟩ := List.mem_map.mp he
    exact idx.bind_exists n d target ht

end Vnpm.Graph
