import Vnpm.Proofs.InstallDiff
import Vnpm.Install.Materialize
import Vnpm.Runtime.Unpack

namespace Vnpm.Install.Diff

open Graph

theorem childAt_some (tree : Tree) (children : List String) (path : String) (n : Node) :
    childAt tree (.ofList children) path = some n ↔ path ∈ children ∧ tree.node? path = some n := by
  simp [childAt]

theorem childAt_absent (tree : Tree) (children : List String) (path : String)
    (missing : path ∉ children) : childAt tree (.ofList children) path = none := by
  simp [childAt, missing]

/-- In the ordinary, non-bundled branch of walk, a slot listed only by the
    actual parent is removed even if the ideal inventory contains its path. -/
theorem remove_if_unlisted (i : Input) (actual ideal : List String) (path : String) (n : Node)
    (old : path ∈ actual) (lookup : i.actual.tree.node? path = some n) (unlisted : path ∉ ideal) :
    decideEdit i path (childAt i.actual.tree (.ofList actual) path)
      ((childAt i.ideal.tree (.ofList ideal) path).filter (active i.ideal.tree i.options)) =
      some (.remove n) := by
  rw [removed_iff, childAt_some, childAt_absent _ _ _ unlisted]
  exact ⟨⟨old,lookup⟩, rfl⟩

theorem no_remove_if_listed (i : Input) (actual ideal : List String) (path : String) (n : Node)
    (listed : path ∈ ideal) (lookup : i.ideal.tree.node? path = some n)
    (live : active i.ideal.tree i.options n = true) (prior : Node) :
    decideEdit i path (childAt i.actual.tree (.ofList actual) path)
      ((childAt i.ideal.tree (.ofList ideal) path).filter (active i.ideal.tree i.options)) ≠
      some (.remove prior) := by
  rw [ne_eq, removed_iff, (childAt_some _ _ _ _).mpr ⟨listed,lookup⟩]
  simp [live]

theorem materialized_regular (n : Node) (self : n.link = some n.location) :
    (materializedNode n).isLink = false ∧ (materializedNode n).resolved = n.resolved := by
  simp [materializedNode, self, Node.isLink]

theorem materialized_other (n : Node) (other : n.link ≠ some n.location) :
    materializedNode n = n := by
  simp [materializedNode, other]

theorem materialized_safe (n : Node) :
    (materializedNode n).location = n.location ∧ (materializedNode n).path = n.path ∧
      (materializedNode n).name = n.name ∧
      Materialize.writable (materializedNode n) = Materialize.writable n := by
  unfold materializedNode
  split <;> exact ⟨rfl, rfl, rfl, rfl⟩

theorem materialized_lookup (tree : Tree) (loc : String) :
    (materialized tree).node? loc = (tree.node? loc).map materializedNode := by
  unfold materialized Tree.node?
  split
  · exact Std.HashMap.getElem?_map
  · rename_i h
    have absent := Std.HashMap.any_eq_false_iff_forall_mem_getElem.mp (Bool.eq_false_iff.mpr h)
    cases found : tree.nodes[loc]? with
    | none => rfl
    | some n =>
      obtain ⟨mem, eq⟩ := Std.HashMap.getElem?_eq_some_iff.mp found
      have ne := absent loc mem
      rw [eq] at ne
      simp [materialized_other n (by simpa using ne)]

theorem no_self_link (tree : Tree) (loc : String) (n : Node)
    (found : (materialized tree).node? loc = some n) : n.link ≠ some n.location := by
  rw [materialized_lookup, Option.map_eq_some_iff] at found
  obtain ⟨previous, _, rfl⟩ := found
  unfold materializedNode
  split
  · simp
  · simpa using ‹¬ (previous.link == some previous.location) = true›

theorem index_tree (tree : Tree) : (index tree).tree = tree := by
  unfold index
  generalize tree.order.reverse = rows
  generalize hi : Index.mk tree {} {} = initial
  have initial_tree : initial.tree = tree := by rw [← hi]
  clear hi
  induction rows generalizing initial with
  | nil => exact initial_tree
  | cons loc rest ih =>
    simp only [List.forIn_cons, Id.run, Bind.bind, pure] at ih ⊢
    cases tree.node? loc with
    | none => exact ih initial initial_tree
    | some n =>
      dsimp only
      cases n.parent with
      | some p =>
        apply ih
        exact initial_tree
      | none =>
        dsimp only
        cases n.fsParent <;> apply ih <;> exact initial_tree

/-- The desired-node lookup used by calculate and walk cannot stage a
    self-link or turn an unwritable location into a writable one. -/
theorem indexed_child (tree : Tree) (children : List String) (path : String) (n : Node)
    (found : childAt (index (materialized tree)).tree (.ofList children) path = some n) :
    n.link ≠ some n.location ∧ ∃ original, tree.node? path = some original ∧
      n.location = original.location ∧ n.path = original.path ∧ n.name = original.name ∧
      Materialize.writable n = Materialize.writable original := by
  rw [childAt_some, index_tree] at found
  refine ⟨no_self_link _ _ _ found.2, ?_⟩
  have lookup := found.2
  rw [materialized_lookup, Option.map_eq_some_iff] at lookup
  obtain ⟨original, seen, rfl⟩ := lookup
  exact ⟨original, seen, materialized_safe original⟩

theorem materialized_unchanged (tree : Tree)
    (normal : ∀ loc n, tree.node? loc = some n → n.link ≠ some n.location) :
    materialized tree = tree := by
  unfold materialized
  split
  · rename_i some_self
    obtain ⟨loc, mem, self⟩ := Std.HashMap.any_eq_true_iff_exists_mem_getElem.mp some_self
    have found : tree.node? loc = some tree.nodes[loc] :=
      Std.HashMap.getElem?_eq_some_iff.mpr ⟨mem,rfl⟩
    exact False.elim (normal loc _ found (by simpa using self))
  · rfl

end Vnpm.Install.Diff

namespace Vnpm.Runtime.Unpack

open Graph Install

theorem retiredSource_iff (plan : Install.Diff.Plan) (path : String) :
    retiredSource plan path = true ↔
      ∃ c ∈ plan.changes, c.parent = "" ∧ (c.edit.action = .remove ∨ c.edit.action = .change) ∧
        (path = c.edit.node.path ∨ (c.edit.node.path.toList ++ ['/']) <+: path.toList) := by
  rw [retiredSource, Array.any_eq_true']
  apply exists_congr
  intro c
  apply and_congr_right
  intro _
  cases c with
  | mk edit parent =>
    cases edit <;> by_cases top : parent = "" <;>
      simp [Retirement.shallow, RegistrySource.prefixPath, Install.Diff.Edit.node, Install.Diff.Edit.action, top]

theorem source_retained (plan : Install.Diff.Plan) (path : String)
    (disjoint : ∀ c ∈ plan.changes, c.parent = "" → c.edit.action ≠ .add →
      path ≠ c.edit.node.path ∧ ¬ (c.edit.node.path.toList ++ ['/']) <+: path.toList) :
    retiredSource plan path = false := by
  apply Bool.eq_false_iff.mpr
  rw [ne_eq, retiredSource_iff]
  rintro ⟨c, mem, top, action, within⟩
  have out := disjoint c mem top (by rcases action with h|h <;> simp [h])
  simp [out.1, out.2] at within

end Vnpm.Runtime.Unpack
