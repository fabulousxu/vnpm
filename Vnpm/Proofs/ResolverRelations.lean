import Vnpm.Resolver.Relations

namespace Vnpm.Resolver

open Graph

theorem edge_by_name (t : Tree) (parent name : String) :
    edge? t parent name = (t.edgesOut parent).find? (fun e => (slotKey e.name) == (slotKey name)) := by
  simp only [edge?, Dependency.indexKey_eq]

theorem edge_first_iff (t : Tree) (parent name : String) (e : Edge) :
    edge? t parent name = some e ↔ (slotKey e.name) = (slotKey name) ∧
      ∃ before after, t.edgesOut parent = before ++ e :: after ∧
        ∀ other ∈ before, (slotKey other.name) ≠ (slotKey name) := by
  simp [edge_by_name,List.find?_eq_some_iff_append]

theorem edge_none_iff (t : Tree) (parent name : String) :
    edge? t parent name = none ↔ ∀ e ∈ t.edgesOut parent, (slotKey e.name) ≠ (slotKey name) := by
  simp [edge_by_name,List.find?_eq_none]

theorem searchSlots_child (t : Tree) (name : String) (parents : List String) :
    (t.searchSlots (slotKey name) parents).map Prod.snd =
      parents.findSome? (fun p => child? t p name) := by
  induction parents with
  | nil => rfl
  | cons p ps ih =>
    simp only [Index.searchSlots, List.findSome?_cons, child?] at *
    cases h : t.slots[(p, (slotKey name))]? with
    | none => simpa [h] using ih
    | some loc =>
      cases found : t.nodes[loc]? <;> simp [Tree.node?, found]
      simpa using ih

theorem resolve_direct (t : Tree) (parent name : String) :
    resolve? t parent name =
      (t.node? parent).bind (fun n => n.search.findSome? fun p => child? t p name) := by
  simp [resolve?, searchSlots_child]

theorem deepest_first (t : Tree) (start name loc : String) (ok : deepest? t start name = some loc) :
    nestable t name loc = true ∧ ∃ n before after, t.node? start = some n ∧
      n.search = before ++ loc :: after ∧ ∀ x ∈ before, nestable t name x = false := by
  obtain ⟨n, hn, found⟩ := Option.bind_eq_some_iff.mp ok
  obtain ⟨pass, a, b, hab, prior⟩ := List.find?_eq_some_iff_append.mp found
  exact ⟨pass, n, a, b, hn, hab, by simpa using prior⟩

theorem integrity_priority (a b : Node) (names : a.name = b.name)
    (child : a.isRoot = false) (ha : a.integrity ≠ "") (hb : b.integrity ≠ "") :
    sameContent a b = true ↔ a.integrity = b.integrity := by
  simp [sameContent, names, child, ha, hb]

theorem pruned_internal (t : Tree) (keep : Edge → Bool) (items : List String) :
    let left := pruneExternal t keep items
    ∀ loc ∈ left, internal t keep (.ofList left) loc = true := by
  induction items using (measure (fun xs : List String => xs.length)).wf.induction with
  | h items ih =>
    rw [pruneExternal.eq_1]
    dsimp only
    split
    · exact ih _ (by assumption)
    · rename_i h
      exact List.length_filter_eq_length_iff.mp
        (Nat.le_antisymm (List.length_filter_le _ _) (Nat.le_of_not_gt h))

/-- Every subset already closed over incoming edges survives pruning. -/
theorem pruned_maximal (t : Tree) (keep : Edge → Bool) (items group : List String)
    (within : group ⊆ items)
    (closed : ∀ loc ∈ group, internal t keep (.ofList group) loc = true) :
    group ⊆ pruneExternal t keep items := by
  induction items using (measure (fun xs : List String => xs.length)).wf.induction with
  | h items ih =>
    rw [pruneExternal.eq_1]
    dsimp only
    split
    · apply ih _ (by assumption)
      intro loc mem
      apply List.mem_filter.mpr
      refine ⟨within mem, ?_⟩
      have hclosed := closed loc mem
      simp [internal] at hclosed ⊢
      exact fun e he => (hclosed e he).imp_right (@within _)
    · exact within

theorem replacement_external (t : Tree) (cur candidate : Node) (ignored : List String)
    (sameRules : Bool) (group : Locations)
    (deps : gather t [cur.location] (fun e => e.dest != some cur.location && e.problem.isNone) = .ok group)
    (ok : canReplace t cur candidate ignored sameRules = .ok true)
    (e : Edge) (incoming : e ∈ t.edgesIn cur.location)
    (external : e.src ∉ group) (protectedEdge : ignoredPeer t cur ignored e = false) :
    satisfies t candidate e = true := by
  unfold canReplace at ok
  split at ok
  · simp [pure, Except.pure] at ok
  split at ok
  · simp [pure, Except.pure] at ok
  simp [deps, bind, Except.bind, pure, Except.pure] at ok
  simpa [permits, protectedEdge, external] using ok e incoming

end Vnpm.Resolver
