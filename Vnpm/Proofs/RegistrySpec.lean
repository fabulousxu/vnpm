import Vnpm.Package.Spec.Registry

namespace Vnpm.Package

theorem Name.new_is_old {name : String} (h : Name.validNew name) : Name.validOld name :=
  (Bool.and_eq_true_iff.mp h).1

namespace Spec

theorem request_valid {name raw : Option String} {text n : String} {req : Request}
    (h : request name text raw = .ok req) (named : req.name = some n) :
    Name.validOld n := by
  unfold request at h
  simp only at h
  split at h
  · simp only [validateName] at h
    split at h
    · contradiction
    · rename_i valid
      cases h
      simp [Name.validOld] at *
      grind
  · rename_i absent
    cases h
    exact False.elim (absent n named)

theorem version_spec {req : Request} {v : SemVer.Version} (h : registry req = .ok (.version v)) :
    SemVer.parse (SemVer.trim req.rawSpec) true = some v := by
  unfold registry at h
  simp only at h
  split at h
  · cases h
    assumption
  · split at h
    · cases h
    · split at h <;> cases h

theorem range_spec {req : Request} {range : SemVer.Range} (h : registry req = .ok (.range range)) :
    SemVer.parse (SemVer.trim req.rawSpec) true = none ∧
      SemVer.Range.parse (SemVer.trim req.rawSpec) true = some range := by
  unfold registry at h
  simp only at h
  split at h
  · cases h
  · split at h
    · cases h
      constructor <;> assumption
    · split at h <;> cases h

theorem tag_spec {req : Request} {tag : String} (h : registry req = .ok (.tag tag)) :
    tag = SemVer.trim req.rawSpec ∧ Name.urlSafe tag ∧
      SemVer.parse tag true = none ∧ SemVer.Range.parse tag true = none := by
  unfold registry at h
  simp only at h
  split at h
  · cases h
  · split at h
    · cases h
    · split at h
      · cases h
      · cases h
        simp_all

theorem purl_exact {req : Request} {kind registryUrl result : String}
    (h : purl req kind registryUrl = .ok result) : kind = "version" ∧ req.name.isSome := by
  unfold purl at h
  split at h
  · cases h
  · split at h
    · cases h
    · simp_all

end Spec
end Vnpm.Package
