import Vnpm.Archive.PackSource

namespace Vnpm.Archive.PackSource

open Package Config Registry.ReleasePolicy

theorem alias_subject (r target : Spec.Request) (k : Spec.Constraint) :
    subject ⟨r,.alias target k⟩ = target.name.getD "" := by rfl

theorem alias_default (cfg : Layers) (r target : Spec.Request) (k : Spec.Constraint)
    (keep : exempt (target.name.getD "") (patterns cfg) = false) :
    preferences cfg ⟨r,.alias target k⟩ = cfg := by
  simp [preferences,alias_subject,keep,Spec.Result.type]

theorem without_age (cfg : Layers) (s : Source) (key : String)
    (h : key = "before" ∨ key = "min-release-age") : (withoutCutoff cfg).read s key = none := by
  simp [withoutCutoff,Layers.read]
  grind

theorem alias_exempt (cfg : Layers) (r target : Spec.Request) (k : Spec.Constraint)
    (skip : exempt (target.name.getD "") (patterns cfg) = true) (now : Int) :
    cutoff (preferences cfg ⟨r,.alias target k⟩) now = none := by
  simp [preferences,alias_subject,skip,Spec.Result.type]
  simp [cutoff,priority,without_age cfg _ "before" (.inl rfl),without_age cfg _ "min-release-age" (.inr rfl)]

variable {s resolved : Spec.Result} {pkg : Json} {expected : Option String}

theorem registry_remote (registry : s.registry = true) (ok : check s resolved pkg = .ok expected) :
    ∃ url, resolved.source = .remote url := by
  cases h : resolved.source <;> simp [check,registry,remote,h] at ok ⊢

theorem registry_url (registry : s.registry = true) (ok : check s resolved pkg = .ok expected) :
    (pkg.get "dist").text "tarball" = pkg.text "_resolved" := by
  apply Decidable.byContradiction
  intro h
  simp [check,registry,h] at ok

theorem registry_claim (registry : s.registry = true) (ok : check s resolved pkg = .ok expected) :
    Registry.Manifest.integrity (pkg.get "dist") = expected ∧
      (claimed (pkg.get "dist") = true → expected.isSome = true) := by
  cases h : Registry.Manifest.integrity (pkg.get "dist") <;>
    by_cases supplied : claimed (pkg.get "dist") <;>
    simp [check,registry,h,supplied] at ok ⊢ <;> split at ok <;> simp_all <;> rw [← ok] <;> rfl

theorem local_rejected (registry : s.registry = true) (r : Spec.Request) (l : Spec.Local) (p : Json) :
    check s ⟨r,.path l⟩ p = .error ⟨"ERR_INVALID_URL","Invalid URL"⟩ := by
  simp [check,registry,remote]

end Vnpm.Archive.PackSource
