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

theorem bin_source_external (project : String) (row : BinLinks.Owned) (roots : List String)
    (how : Access) (entry : BinLinks.Entry) (outside : how ≠ .project)
    (ok : binSource project row roots = some (how,entry)) :
    row.linked = true ∧ access project row.owner roots = how ∧
      GlobalLayout.relativeScript row.owner (Path.absolute project row.entry.script) = some entry.script ∧
      entry.destination = row.entry.destination ∧ entry.target = row.entry.target := by
  simp [binSource] at ok
  split at ok
  · simp at ok
    exact (outside ok.1.symm).elim
  · simp [guard, Option.bind_eq_some_iff] at ok
    grind

theorem bin_source_read_only (project : String) (row : BinLinks.Owned) (how : Access)
    (entry : BinLinks.Entry) (external : row.owner ≠ project)
    (sibling : row.owner.startsWith (project ++ "/") = false)
    (ok : binSource project row [] = some (how,entry)) :
    how = .readOnly ∧ row.linked = true ∧ BinLinks.safe entry.script = true := by
  have use : access project row.owner [] = .readOnly := by simp [access, external, sibling]
  have outside : how ≠ .project := by
    simp [binSource, use, guard, Option.bind_eq_some_iff,
      show (Access.readOnly == .project) = false by rfl] at ok
    grind
  obtain ⟨link, what, rel, _⟩ := bin_source_external project row [] how entry outside ok
  refine ⟨what.symm.trans use, link, ?_⟩
  simp only [GlobalLayout.relativeScript] at rel
  split at rel <;> simp_all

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
