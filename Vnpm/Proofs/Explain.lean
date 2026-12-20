import Vnpm.Graph.Explain

namespace Vnpm.Graph.Explain

theorem selected_iff (tree : Tree) (cwd : String) (args : List String) (allowed : Locations) (loc : String) :
    loc ∈ selected tree cwd args allowed ↔
    (∃ arg ∈ args, ∃ n ∈ lookup tree cwd arg, n.location = loc) ∧
    (allowed.isEmpty = true ∨ loc ∈ allowed) := by
  simp only [selected, List.mem_filter, List.mem_eraseDups, List.mem_map, List.mem_flatMap,
    Bool.or_eq_true, Std.HashSet.contains_iff_mem]
  constructor
  · rintro ⟨⟨n, ⟨arg, ha, hn⟩, h⟩, permitted⟩
    exact ⟨⟨arg, ha, n, hn, h⟩, permitted⟩
  · rintro ⟨⟨arg, ha, n, hn, h⟩, permitted⟩
    exact ⟨⟨n, ⟨arg, ha, hn⟩, h⟩, permitted⟩

theorem reasons_iff (tree : Tree) (loc : String) (edge : Edge) :
    edge ∈ reasons tree loc ↔ edge ∈ tree.edgesIn loc ∧
      (edge.problem = none ∨ edge.src = "") := by
  simp [reasons, retained, String.isEmpty_iff]

theorem cut_cycle (ctx : Context) (loc : String) (n : Node) (seen : Locations)
    (cache : Map Json) (fuel : Nat) (h : ctx.tree.node? loc = some n)
    (missing : cache[loc]? = none) (nonroot : n.isRoot = false) (visited : loc ∈ seen) :
    produce ctx loc seen cache true (fuel + 1) = .ok (identity n, cache) := by
  simp [produce, missing, h, nonroot, visited]
  rfl

theorem cached (ctx : Context) (loc : String) (seen : Locations)
    (cache : Map Json) (value : Json) (fuel : Nat) (h : cache[loc]? = some value) :
    produce ctx loc seen cache true (fuel + 1) = .ok (value, cache) := by
  simp [produce, h]
  rfl

end Vnpm.Graph.Explain

namespace Vnpm.Graph.Bundle

theorem top_level (tree : Tree) (n : Node) (loc : String)
    (found : tree.node? loc = some n) (no_parent : n.parent = none) :
    bundler tree loc = none := by
  simp [bundler, lookup, found, no_parent]

end Vnpm.Graph.Bundle
