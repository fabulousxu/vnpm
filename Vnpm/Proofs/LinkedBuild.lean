import Vnpm.Lifecycle.LinkedBuild
import Vnpm.Graph.Actual
import Vnpm.Proofs.Build

namespace Vnpm

open Graph

namespace Install.Rebuild

theorem retained_iff {t : Tree} {inert : Locations} {p : Diff.Plan} {n : Node} :
    n ∈ retained t inert p ↔
      (∃ loc ∈ p.unchanged.toList, t.node? loc = some n) ∧
      p.ignored.contains n.location = false ∧ managed t inert n := by
  simp [retained, List.mem_filterMap]

theorem retained_link {t : Tree} {inert : Locations} {p : Diff.Plan} {n : Node}
    (h : n ∈ retained t inert p) :
    n.isLink ∧ ((n.parent = some "" ∧ inert.contains n.location = false) ∨
      projectTop t n.target (t.nodes.size + 1)) := by
  simpa [managed] using (retained_iff.mp h).2.2

end Install.Rebuild

namespace Graph.Actual

theorem synthetic_vacant {opts : Options} {known : Map Node} {pkg : Json}
    {name path : String} (present : known.contains (Location.dependency "" name)) :
    workspaceLink opts known pkg name path = none := by
  simp [workspaceLink, guard, present]

theorem declared_missing {opts : Options} {known : Map Node} {pkg : Json}
    {name path field : String} {spec : Json}
    (kind : field ∈ ["dependencies","devDependencies","optionalDependencies","peerDependencies"])
    (decl : (pkg.get field).get? name = some spec) :
    workspaceLink opts known pkg name path = none := by
  have miss : (["dependencies","devDependencies","optionalDependencies","peerDependencies"].all
      (fun k => ((pkg.get k).get? name).isNone)) = false := by
    apply Bool.eq_false_iff.mpr
    intro ok
    simpa [decl] using List.all_eq_true.mp ok field kind
  unfold workspaceLink
  rw [miss]
  simp [guard]

theorem missing_target {opts : Options} {known : Map Node} {pkg : Json}
    {name path : String} (absent : Config.Path.relative opts.root path ∉ known) :
    workspaceLink opts known pkg name path = none := by
  simp [workspaceLink,Std.HashMap.getElem?_eq_none absent]

theorem occupied_iff {key : String} {nodes : List Node} :
    key ∈ occupied nodes ↔
      ∃ n ∈ nodes, n.location = Location.dependency "" n.name ∧ slotKey n.name = key := by
  simp only [occupied,Std.HashSet.mem_ofList,List.contains_iff_mem,List.mem_filterMap]
  constructor
  · rintro ⟨n,mem,hit⟩
    refine ⟨n,mem,?_⟩
    split at hit
    · rename_i child
      exact ⟨beq_iff_eq.mp child,Option.some.inj hit⟩
    · contradiction
  · rintro ⟨n,mem,child,rfl⟩
    exact ⟨n,mem,by simp [child]⟩

theorem fill_sublist (used : Std.HashSet String) (xs : List Node) :
    (fillSlots used xs).Sublist xs := by
  induction xs generalizing used with
  | nil => exact List.Sublist.refl _
  | cons n ns ih =>
    simp only [fillSlots]
    split
    · exact (ih _).cons _
    · exact (ih _).cons_cons _

theorem fill_keys (used : Std.HashSet String) (xs : List Node) (key : String) :
    key ∈ (fillSlots used xs).map (fun n => slotKey n.name) ↔
      key ∉ used ∧ key ∈ xs.map (fun n => slotKey n.name) := by
  induction xs generalizing used with
  | nil => simp [fillSlots]
  | cons n ns ih =>
    simp only [fillSlots,Std.HashSet.contains_iff_mem]
    split <;> simp only [List.map_cons,List.mem_cons,ih,Std.HashSet.mem_insert] <;> grind

theorem fill_unique (used : Std.HashSet String) (xs : List Node) :
    ((fillSlots used xs).map fun n => slotKey n.name).Nodup := by
  induction xs generalizing used with
  | nil => simp [fillSlots]
  | cons n ns ih =>
    simp only [fillSlots]
    split
    · exact ih _
    · rw [List.map_cons,List.nodup_cons]
      exact ⟨by simp [fill_keys],ih _⟩

theorem first_available (used : Std.HashSet String) (n : Node) (before after : List Node)
    (free : slotKey n.name ∉ used) (first : ∀ x ∈ before, slotKey x.name ≠ slotKey n.name) :
    n ∈ fillSlots used (before ++ n :: after) := by
  induction before generalizing used with
  | nil => simp [fillSlots,Std.HashSet.contains_iff_mem,free]
  | cons x xs ih =>
    have ne := first x (by simp)
    have rest := fun y (h : y ∈ xs) => first y (by simp [h])
    simp only [List.cons_append,fillSlots]
    split
    · exact ih _ free rest
    · exact List.mem_cons_of_mem _ (ih _ (by simp [free,ne]) rest)

theorem real_child_protected {nodes : List Node} {n : Node} (candidates : List Node)
    (mem : n ∈ nodes) (child : n.location = Location.dependency "" n.name) :
    slotKey n.name ∉ (fillSlots (occupied nodes) candidates).map (fun x => slotKey x.name) := by
  rw [fill_keys]
  exact fun h => h.1 (occupied_iff.mpr ⟨n,mem,child,rfl⟩)

end Graph.Actual

namespace Lifecycle.LinkedBuild

open Install.Isolated

theorem trusted_source (s : ScriptIdentity.Subject) (physical : Node) (store : Bool) :
    (identity s physical store).toInbound = s.toInbound ∧
    (identity s physical store).links = s.links := by
  cases store <;> simp [identity]

theorem script_independent (s : ScriptIdentity.Subject) (origin physical : Node)
    (e : Item) (store : Bool) (a b : Json) (o : Build.Settings) :
    Build.runnable o (buildItem s origin physical e store a) =
      Build.runnable o (buildItem s origin physical e store b) := by
  rfl

theorem no_duplicate {o : Build.Settings} {xs : List Build.Item} {links : Bool} {h : Build.Hook}
    (link : h.item.node.isLink) (store : h.item.target.inStore) :
    h ∉ (Build.batch o xs links).hooks := by
  intro mem
  have ok := (Build.permitted mem).2.1
  simp [Build.runnable,Build.Item.storeLink,link,store] at ok

theorem logical_origin (s : ScriptIdentity.Subject) (origin physical : Node)
    (e : Item) (store : Bool) (scripts : Json) :
    (buildItem s origin physical e store scripts).target.location = origin.location ∧
    (buildItem s origin physical e store scripts).target.path = physical.realpath := by
  exact ⟨rfl,rfl⟩

end Lifecycle.LinkedBuild
end Vnpm
