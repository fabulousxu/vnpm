import Vnpm.Package.Spec.Registry

namespace Vnpm.Package

theorem Name.new_is_old {name : String} (h : Name.validNew name) : Name.validOld name :=
  (Bool.and_eq_true_iff.mp h).1

namespace Name

theorem warnings_order (name : String) :
    warnings name =
      (if builtins.contains (JS.lower name) then [name ++ " is a core module name"] else []) ++
      (if Utf16.length name > 214 then ["name can no longer contain more than 214 characters"] else []) ++
      (if JS.lower name != name then ["name can no longer contain capital letters"] else []) ++
      (if ((name.splitOn "/").getLast?.getD "").toList.any ("~'!()*".contains ·) then
        ["name can no longer contain special characters (\"~'!()*\")"] else []) := by
  unfold warnings
  by_cases h₁ : builtins.contains (JS.lower name) = true <;>
    by_cases h₂ : Utf16.length name > 214 <;>
    by_cases h₃ : (JS.lower name != name) = true <;>
    by_cases h₄ : ((name.splitOn "/").getLast?.getD "").toList.any ("~'!()*".contains ·) = true <;>
    simp only [h₁, h₂, h₃, h₄, ↓reduceIte] <;> rfl

theorem capital_at (name : String) (changed : JS.lower name ≠ name) :
    (warnings name)[(if builtins.contains (JS.lower name) then 1 else 0) +
      (if Utf16.length name > 214 then 1 else 0)]? =
      some "name can no longer contain capital letters" := by
  rw [warnings_order]
  split <;> split <;> simp [changed]

theorem builtin_first (name : String) (core : builtins.contains (JS.lower name)) :
    (warnings name).head? = some (name ++ " is a core module name") := by
  rw [warnings_order,ite_eq_left core]
  rfl

theorem valid_new_iff (name : String) :
    validNew name ↔ validOld name ∧ JS.lower name ∉ builtins ∧ Utf16.length name ≤ 214 ∧
      JS.lower name = name ∧
      ((name.splitOn "/").getLast?.getD "").toList.any ("~'!()*".contains ·) = false := by
  simp [validNew,warnings_order]

theorem new_lower {name : String} (valid : validNew name) : JS.lower name = name :=
  ((valid_new_iff name).mp valid).2.2.2.1

end Name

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
