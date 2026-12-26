import Vnpm.Resolver.Mutation
import Vnpm.Install.Ci

namespace Vnpm.Resolver.Mutation

open Graph

/-- The fresh slot is registered first. A new physical target contributes
    exactly one additional location. Existing and self targets add none. -/
theorem placement_locations (t : Tree) (fresh : Node) (pkg : Json) :
    (placementRows t fresh pkg).map Node.location =
      fresh.location :: (fresh.link.filter fun dest =>
        dest != fresh.location && !t.nodes.contains dest).toList := by
  cases h : fresh.link with
  | none => simp [placementRows, h]
  | some dest =>
    by_cases same : dest = fresh.location <;> cases found : t.nodes.contains dest <;>
      simp [placementRows, h, same, found, Node.create, Option.filter]

theorem placement_members (t : Tree) (fresh : Node) (pkg : Json) (loc : String) :
    loc ∈ (placementRows t fresh pkg).map Node.location ↔
      loc = fresh.location ∨ fresh.link = some loc ∧ loc ≠ fresh.location ∧ t.nodes.contains loc = false := by
  rw [placement_locations]
  simp

theorem placement_unique (t : Tree) (fresh : Node) (pkg : Json) :
    ((placementRows t fresh pkg).map Node.location).Nodup := by
  rw [placement_locations]
  cases h : fresh.link with
  | none => simp
  | some dest =>
    by_cases same : dest = fresh.location
    · simp [Option.filter, same]
    · have back := Ne.symm same
      cases found : t.nodes.contains dest <;> simp [Option.filter, same, back, found]

private theorem bind_ok {ε α β : Type} {x : Except ε α} {f : α → Except ε β}
    {out : β} (h : (x >>= f) = .ok out) : ∃ a, x = .ok a ∧ f a = .ok out := by
  cases x with
  | error e => contradiction
  | ok v => exact ⟨v, rfl, h⟩

private theorem index_order (opts : Options) (records : List Node) (locked : Json)
    (cache : Node.DirectoryCache) (prior : Graph.Map Node.Declaration)
    (idx : Index) (removed : Graph.Map Nat)
    (ok : Index.inventory opts records locked cache prior = .ok (idx, removed)) :
    idx.order = records.map Node.location := by
  unfold Index.inventory at ok
  obtain ⟨a, _, first⟩ := bind_ok ok
  obtain ⟨b, _, second⟩ := bind_ok first
  injection second with same
  exact (congrArg (fun pair : Index × Graph.Map Nat => pair.1.order) same).symm

private theorem survivors_sublist (removed : Graph.Map Nat) (records : List Node) :
    (Index.survivors removed records).Sublist records := by
  simpa only [Index.survivors, List.zipIdx_map_fst] using
    (List.filter_sublist (p := fun (n, i) => Index.retained removed i n.location)
      (l := records.zipIdx)).map Prod.fst

/-- A collision can remove a subtree when the index is rebuilt, but it cannot
    reverse any two surviving locations. -/
theorem build_order (opts : Options) (records : List Node) (locked : Json)
    (cache : Node.DirectoryCache) (prior : Graph.Map Node.Declaration) (idx : Index)
    (ok : Index.build opts records locked cache prior = .ok idx) :
    idx.order.Sublist (records.map Node.location) := by
  unfold Index.build at ok
  obtain ⟨⟨first, removed⟩, step, result⟩ := bind_ok ok
  dsimp only at result
  split at result
  · injection result with eq
    subst idx
    rw [index_order _ _ _ _ _ _ _ step]
    exact .refl _
  · obtain ⟨⟨second, removed'⟩, rebuilt, done'⟩ := bind_ok result
    injection done' with eq
    subst idx
    rw [index_order _ _ _ _ _ _ _ rebuilt]
    exact (survivors_sublist removed records).map _

private theorem override_order (before after : Tree)
    (ok : Overrides.applyProject before true = .ok after) : after.order = before.order := by
  unfold Overrides.applyProject at ok
  split at ok
  · dsimp only at ok
    split at ok
    · injection ok with same
      subst after
      rfl
    · obtain ⟨table, _, applied⟩ := bind_ok ok
      unfold Overrides.applyTable at applied
      obtain ⟨known, _, begin'⟩ := bind_ok applied
      obtain ⟨rows, _, done'⟩ := bind_ok begin'
      injection done' with same
      subst after
      rfl
  · contradiction

private theorem prepare_order (idx : Index) (prior : Graph.Map Index.Prior)
    (edges : Graph.Map (List Edge)) :
    (Graph.Append.prepare idx prior edges).order = idx.order := by
  unfold Graph.Append.prepare
  dsimp only
  split
  · rfl
  · split <;> rfl

theorem reconnect_order (t next : Tree) (rows : List Node) (fresh : List String) (legacy : Bool)
    (ok : reconnect t rows fresh legacy = .ok next) :
    next.order.Sublist (rows.map Node.location) := by
  unfold reconnect at ok
  obtain ⟨idx, step, done'⟩ := bind_ok ok
  have order := build_order _ _ _ _ _ _ step
  rw [override_order _ _ done']
  split
  · exact order
  · rw [prepare_order]
    exact order

private theorem flatMap_order {α β : Type} {xs ys : List α} (f : α → List β)
    (sub : xs.Sublist ys) : (xs.flatMap f).Sublist (ys.flatMap f) := by
  induction sub with
  | slnil => exact .refl _
  | cons x _ ih => exact ih.trans (List.sublist_append_right (f x) _)
  | cons_cons x _ ih => exact ih.append_left (f x)

/-- At the reconnect step used by insert, ci validation cannot move a
    new target's errors ahead of its new slot's errors. This also covers
    rebuilding with overrides, where some rows may have been removed. -/
theorem ci_placement_order (t next locked : Tree) (plan : Patches.Plan)
    (prior : List Node) (fresh : Node) (pkg : Json) (legacy : Bool)
    (ok : reconnect t (prior ++ placementRows t fresh pkg)
          ((placementRows t fresh pkg).map Node.location) legacy = .ok next) :
    let target := fresh.link.filter (fun dest => dest != fresh.location && !t.nodes.contains dest)
    let order := prior.map Node.location ++ fresh.location :: target.toList
    (Install.Ci.compareTrees locked next plan).Sublist
      (Install.Ci.compareTrees locked {next with order, appendState := none} plan) := by
  have sub := reconnect_order _ _ _ _ _ ok
  rw [List.map_append, placement_locations] at sub
  dsimp only [Install.Ci.compareTrees, Install.Ci.inventory, Install.Ci.ofTree, Tree.all]
  apply flatMap_order
  apply List.Sublist.map
  exact sub.filterMap next.node?

private theorem skip_fast_link (t : Tree) (target : String) (fresh : Node) (legacy : Bool)
    (link : fresh.isLink = true) : Graph.Append.tryInsert? t target fresh legacy = none := by
  cases ok : Graph.Append.tryInsert? t target fresh legacy with
  | none => rfl
  | some hit =>
    obtain ⟨state, _, rest⟩ := Option.bind_eq_some_iff.mp ok
    obtain ⟨_, _, rest⟩ := Option.bind_eq_some_iff.mp rest
    obtain ⟨next, entry, _⟩ := Option.bind_eq_some_iff.mp rest
    obtain ⟨_, ran, _⟩ := Option.bind_eq_some_iff.mp entry
    simp [guard, link, failure] at ran

/-- With no existing child, a link uses the full reconnect path and
    returns directly. The diagnostic order thus holds on insert's result. -/
theorem ci_new_link (t locked : Tree) (plan : Patches.Plan)
    (target : String) (dep : Node) (legacy : Bool) (ignored : List EdgeId)
    (result : Change)
    (absent : child? t target (clone t target dep).name = none)
    (link : (clone t target dep).isLink = true)
    (ok : insert t target dep legacy ignored = .ok result) :
    let fresh := clone t target dep
    let dest := fresh.link.filter (fun loc => loc != fresh.location && !t.nodes.contains loc)
    let order := t.all.map Node.location ++ fresh.location :: dest.toList
    (Install.Ci.compareTrees locked result.tree plan).Sublist
      (Install.Ci.compareTrees locked {result.tree with order, appendState := none} plan) := by
  unfold insert at ok
  simp only [absent, Option.isNone_none, ite_true, skip_fast_link _ _ _ _ link] at ok
  obtain ⟨next, step, done'⟩ := bind_ok ok
  split at done'
  · injection done' with eq
    subst result
    exact ci_placement_order _ _ _ _ _ _ _ _ step
  · contradiction

end Vnpm.Resolver.Mutation
