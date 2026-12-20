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
