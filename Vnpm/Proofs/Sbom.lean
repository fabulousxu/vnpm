import Vnpm.Commands.Sbom

namespace Vnpm.Graph.Sbom

theorem validation_clean (ctx : Graph.Query.Context) (nodes : List Node) (inv : Inventory)
    (h : validate ctx nodes = .ok inv) : errors ctx.tree nodes = [] := by
  by_cases hbad : errors ctx.tree nodes = []
  · exact hbad
  simp [validate, hbad] at h
  cases h

theorem validation_excludes_errors (ctx : Graph.Query.Context) (nodes : List Node) (inv : Inventory)
    (h : validate ctx nodes = .ok inv) (n : Node) (hn : n ∈ nodes) (e : Edge)
    (he : e ∈ ctx.tree.edgesOut n.location) : problem ctx.tree n e = none := by
  have clean := validation_clean _ _ _ h
  cases hp : problem ctx.tree n e with
  | none => rfl
  | some msg =>
    have member : msg ∈ errors ctx.tree nodes := by
      unfold errors
      exact List.mem_eraseDups.mpr (List.mem_flatMap.mpr ⟨n, hn, List.mem_filterMap.mpr ⟨e, he, hp⟩⟩)
    simp [clean] at member

theorem edges_selected (inv : Inventory) (n child : Node) (e : Edge)
    (h : (e, child) ∈ inv.edges n) :
    e ∈ inv.tree.edgesOut n.location ∧
    ∃ loc ∈ inv.selected, e.dest = some loc ∧ inv.tree.node? loc = some child := by
  simp [Inventory.edges, List.mem_filterMap, Option.bind_eq_some_iff, guard] at h
  grind

theorem invalid_is_error (t : Tree) (src : Node) (e : Edge) (loc : String) (dest : Node)
    (invalid : e.problem = some .invalid) (resolved : e.dest = some loc) (found : t.node? loc = some dest) :
    (problem t src e).isSome = true := by
  simp [problem, invalid, resolved, found]

theorem missing_required_is_error (t : Tree) (src : Node) (e : Edge)
    (missing : e.problem = some .missing) (required : e.kind.isOptional = false) :
    (problem t src e).isSome = true := by
  simp [problem, missing, required, guard]

end Vnpm.Graph.Sbom
