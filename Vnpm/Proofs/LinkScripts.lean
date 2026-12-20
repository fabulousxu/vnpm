import Vnpm.Lifecycle.Link
import Vnpm.Proofs.Build

namespace Vnpm.Lifecycle.Link

open Config Build

theorem same_grants (p : AllowScripts.Resolution) :
    (access .installGlobal p).grants = p ∧ (access .linkLocal p).grants = p :=
  ⟨rfl,rfl⟩

theorem review_before_install (p : AllowScripts.Resolution) :
    (access .installGlobal p).preflight ∧
    (access .installGlobal p).report = false ∧ (access .linkLocal p).report :=
  ⟨rfl,rfl,rfl⟩

theorem export_review (p : AllowScripts.Resolution) (owners : List String) (cfg : Layers) :
    ((access (.exportProject owners) p).build cfg).reviewOnly = some p.entries ∧
    ((access (.exportProject owners) p).build cfg).owners = owners :=
  ⟨rfl,rfl⟩

theorem export_independent (p q : AllowScripts.Resolution) (xs : List Item) (cfg : Layers)
    (owners others : List String) (links : Bool) :
    batch ((access (.exportProject owners) p).build cfg) xs links =
      batch ((access (.exportProject others) q).build cfg) xs links := by
  rfl

theorem export_blocked {p : AllowScripts.Resolution} {owners : List String} {cfg : Layers}
    {xs : List Item} {links : Bool} {h : Hook} (normal : cfg.flag "dangerously-allow-all-scripts" = false)
    (ordinary : h.item.node.workspace = false) :
    h ∉ (batch ((access (.exportProject owners) p).build cfg) xs links).hooks := by
  apply refused normal ordinary
  change AllowScripts.verdict h.item.identity [] ≠ some true
  simp [AllowScripts.verdict]

end Vnpm.Lifecycle.Link
