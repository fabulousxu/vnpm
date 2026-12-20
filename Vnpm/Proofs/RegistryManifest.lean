import Vnpm.Registry.Manifest

namespace Vnpm.Registry.Manifest

theorem selection_source (target : Package.Spec.Request) (doc : Json) (opts : Pick.Options)
    (m : Json) (h : select target doc opts = .ok m) :
    ∃ picked, Pick.pick doc (SemVer.trim target.rawSpec) opts = .ok picked ∧
      m = enrich target doc picked := by
  unfold select at h
  cases hp : Pick.pick doc (SemVer.trim target.rawSpec) opts with
  | error => simp [hp, Except.map] at h
  | ok value =>
    simp [hp, Except.map] at h
    exact ⟨value, rfl, h.symm⟩

theorem selection_failure (target : Package.Spec.Request) (doc : Json) (opts : Pick.Options)
    (e : Pick.Error) (h : Pick.pick doc (SemVer.trim target.rawSpec) opts = .error e) :
    select target doc opts = .error e := by
  simp [select, h, Except.map]

/-- A nonempty registry integrity field, even a malformed one, blocks
    fallback to a weaker SHA-1 field. -/
theorem no_fallback (a b : Json) (same : a.get "integrity" = b.get "integrity")
    (present : Package.Update.truthy (b.get "integrity") = true) : integrity a = integrity b := by
  simp [integrity, same, present]

end Vnpm.Registry.Manifest
