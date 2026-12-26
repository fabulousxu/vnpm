import Vnpm.Commands.Link
import Vnpm.Lifecycle.Link
import Vnpm.Proofs.Build

namespace Vnpm.Lifecycle.Link

open Config Build

theorem configured_first (paths resolved : List String) :
    paths.eraseDups <+: ownerPaths paths resolved := by
  unfold ownerPaths
  rw [List.eraseDups_append]
  exact ⟨_, rfl⟩

theorem owner_paths_exact (paths resolved : List String) (path : String) :
    path ∈ ownerPaths paths resolved ↔ path ∈ paths ∨ path ∈ resolved := by
  simp [ownerPaths, List.mem_eraseDups]

theorem owner_failure_stops (cfg : Layers) (path : String) (err : IO.Error) :
    (LinkCommand.ownerFailure cfg path err).exitCode ≠ 0 := by
  unfold LinkCommand.ownerFailure
  split <;> intro h <;> cases h

theorem owner_errno (cfg : Layers) (path : String) (info : String) (msg : String)
    (err : IO.Error) (errno : Nat)
    (known : (err = .noFileOrDirectory info 2 msg ∧ errno = 2) ∨
      (err = .inappropriateType (some info) 20 msg ∧ errno = 20) ∨
      (err = .invalidArgument (some info) 36 msg ∧ errno = 36) ∨
      (err = .invalidArgument (some info) 40 msg ∧ errno = 40)) :
    (LinkCommand.ownerFailure cfg path err).exitCode.toNat + errno = 256 := by
  rcases known with ⟨rfl,rfl⟩ | ⟨rfl,rfl⟩ | ⟨rfl,rfl⟩ | ⟨rfl,rfl⟩ <;> rfl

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
