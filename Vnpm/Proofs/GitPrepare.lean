import Vnpm.Lifecycle.GitPrepare

namespace Vnpm.Lifecycle.GitPrepare

open Config

theorem ignored {access : Prepare.Policy} (stop : access.ignore = true) (source : String)
    (pkg : Json) (seen : List String) : plan access source pkg seen = .skip := by
  simp [plan, stop]

theorem blocked {access : Prepare.Policy} {source : String}
    (normal : access.bypass = false)
    (ungranted : AllowScripts.verdict (subject access.ctx source) access.entries ≠ some true)
    (pkg : Json) (seen : List String) : plan access source pkg seen = .skip := by
  simp [plan, granted, normal, ungranted]

theorem needed {access : Prepare.Policy} {source : String} {pkg : Json} {seen : List String}
    (go : plan access source pkg seen ≠ .skip) :
    access.ignore = false ∧ required pkg = true ∧
      (access.bypass = true ∨ AllowScripts.verdict (subject access.ctx source) access.entries = some true) := by
  unfold plan at go
  split at go
  · contradiction
  · rename_i h
    simp [granted, and_assoc] at h
    grind

theorem fresh {access : Prepare.Policy} {source : String} {pkg : Json} {seen trail : List String}
    (go : plan access source pkg seen = .install trail) :
    source ∉ seen ∧ trail = seen ++ [source] ∧ trail.length ≤ 32 := by
  unfold plan at go
  split at go <;> try contradiction
  split at go <;> try contradiction
  split at go <;> try contradiction
  simp at go
  subst trail
  simp_all
  omega

theorem repeated {access : Prepare.Policy} {source : String} {pkg : Json} {seen : List String}
    (again : source ∈ seen) :
    plan access source pkg seen = .skip ∨ plan access source pkg seen = .directory := by
  simp [plan, again]
  grind

theorem inherited (base : Environment) (trail : List String) :
    (installEnv base trail).lookup "_PACOTE_NO_PREPARE_" = some (String.intercalate "\n" trail) := by
  simp [installEnv, Environment.set]

theorem local_scope (cfg : Layers) :
    (options cfg).getLast? = some "--global=false" ∧
      "--no-audit" ∈ options cfg ∧ "--no-save" ∈ options cfg ∧ "--no-dry-run" ∈ options cfg := by
  unfold options
  split <;> simp

theorem offline (cfg : Layers) (stop : cfg.flag "offline" = true) :
    "--offline=true" ∈ options cfg := by
  simp [options, stop]
  exact Or.inr (Or.inr (Or.inr (Or.inl rfl)))

end Vnpm.Lifecycle.GitPrepare
