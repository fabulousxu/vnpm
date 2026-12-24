import Vnpm.Archive.Bundles

namespace Vnpm.Archive.Bundles

open Graph

theorem selected_source (t : Tree) (seen : Locations) (n : Node) (h : selected t seen n = true) :
    n.isRoot = false ∧ ∃ e ∈ t.edgesIn n.location, e.dest = some n.location ∧
      e.src ∈ seen ∧ e.kind.isPeer = false ∧ e.kind ≠ .dev ∧
      ∃ src, t.node? e.src = some src ∧ ∃ name ∈ names src, (slotKey name) = e.indexKey := by
  simpa [selected, eligible, Option.any_eq_true, and_assoc] using h

theorem bundle_edge (t : Tree) (nodes : List Node) (ok : plan t = .ok nodes)
    (n : Node) (mem : n ∈ nodes) :
    n ∈ t.all ∧ ∃ seen, Walk.reachable t [""] (eligible t) = .ok seen ∧ selected t seen n = true := by
  cases h : Walk.reachable t [""] (eligible t) with
  | error e => simp [plan, h, bind, Except.bind] at ok
  | ok seen =>
    simp [plan, h, bind, Except.bind, pure, Except.pure] at ok
    subst nodes
    obtain ⟨item, good⟩ := List.mem_filter.mp mem
    exact ⟨item, seen, rfl, good⟩

theorem directory_safe (n : Node) (dir : String) (ok : directory n = .ok dir) :
    dir = n.target ∧ allowed n.location = true ∧ allowed dir = true := by
  unfold directory at ok
  split at ok <;> simp_all

theorem member_safe (slot file name : String) (ok : path slot file = .ok name) :
    name = Location.join slot file ∧ Packlist.safeName file = true ∧
    safePath (name.splitOn "/") = true ∧
      ∀ p ∈ name.splitOn "/", p.toLower ≠ ".git" ∧ p.toLower ≠ ".npmrc" := by
  unfold path at ok
  dsimp only at ok
  split at ok <;> simp_all [allowed]

end Vnpm.Archive.Bundles
