import Vnpm.Install.Link

namespace Vnpm.Install.Link

open Config Package

theorem named_missing (children : List String) (args : List Spec.Result)
    (a : Spec.Result) (name : String) (named : a.request.name = some name) :
    a ∈ missing children args ↔ a ∈ args ∧ name ∉ children := by
  simp [missing,named]

theorem unnamed_missing (children : List String) (args : List Spec.Result)
    (a : Spec.Result) (unnamed : a.request.name = none) :
    a ∈ missing children args ↔ a ∈ args := by
  simp [missing,unnamed]

theorem safe_slot (modules name path : String) (ok : slot modules name = some path) :
    path = modules ++ "/" ++ name ∧ Package.Name.validOld name = true ∧ BinLinks.safe name = true := by
  simp [slot] at ok
  grind

theorem external_write (project real : String) (authorized : List String)
    (ok : access project real authorized = .explicitRoot) : real ∈ authorized := by
  unfold access at ok
  split at ok
  · contradiction
  · split at ok
    · simpa using ‹authorized.contains real = true›
    · contradiction

theorem default_preserves (cfg : Layers) (s : Resolver.Settings)
    (byDefault : (cfg.find "save").any (·.1 != .defaults) = false)
    (noType : ∀ key ∈ ["save-optional","save-peer","save-dev","save-prod"], cfg.flag key = false) :
    (localSettings cfg s).save = false ∧ (localSettings cfg s).prune = false := by
  simp [localSettings,save,byDefault]
  exact ⟨noType _ (by simp), noType _ (by simp), noType _ (by simp), noType _ (by simp)⟩

theorem always_link (cfg : Layers) (globalMode : Bool) :
    (config cfg globalMode).flag "install-links" = false := by
  rfl

end Vnpm.Install.Link
