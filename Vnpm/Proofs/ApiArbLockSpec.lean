import Vnpm.Api.ArbLockSpec

namespace Vnpm.Api.ArbLockSpec
open Package Package.Update Lockfile.Legacy Lockfile.Legacy.Selection

variable {ctx : Spec.Context} {name : Option String} {lock : Json} {spec : Spec.Result}

theorem label_unique {a b : Check} (h : label a = label b) : a = b := by
  cases a <;> cases b
  all_goals
    try rename_i ka kb; cases ka <;> cases kb
  all_goals
    try rename_i ka; cases ka
  all_goals simp_all [label,Key.label]

theorem key_unique {a b : Key} (h : a.label = b.label) : a = b := by
  cases a <;> cases b <;> simp_all [Key.label]

theorem encoding_unique {a b : Rule} (h : encode a = encode b) : a = b := by
  induction a generalizing b with
  | keep => cases b <;> simp_all [encode]
  | retry => cases b <;> simp_all [encode]
  | read k next ih =>
    cases b <;> simp [encode] at h
    rw [key_unique h.1, ih h.2]
  | branch c yes no iy ino =>
    cases b <;> simp [encode] at h
    rw [label_unique h.1, iy h.2.1, ino h.2.2]

theorem rule_origin (program : Rule) (current : Option Spec.Result)
    (h : run ctx name lock current program = .ok (some spec)) :
    current = some spec ∨ ∃ key : Key, resolveSpec ctx name (lock.get key.label) = .ok spec := by
  induction program generalizing current with
  | keep => exact .inl (by simpa [run] using h)
  | retry => simp [run] at h
  | read key next ih =>
    rw [run] at h
    cases e : resolveSpec ctx name (lock.get key.label) with
    | error _ => rw [e] at h; contradiction
    | ok s =>
      rw [e] at h
      rcases ih (some s) h with found | earlier
      · cases found
        exact .inr ⟨key,e⟩
      · exact .inr earlier
  | branch condition yes no ihYes ihNo =>
    rw [run] at h
    split at h
    · exact ihYes current h
    · exact ihNo current h

theorem spec_origin (h : spec? ctx name lock = some spec) :
    ∃ key : Key, resolveSpec ctx name (lock.get key.label) = .ok spec := by
  unfold spec? at h
  split at h
  · rename_i s eq
    cases h
    exact (rule_origin program none eq).resolve_left (by simp)
  · refine ⟨.version,?_⟩
    simp only [Key.label]
    cases e : resolveSpec ctx name (lock.get "version") <;> simp_all [Except.toOption]

theorem version_priority
    (present : truthy (lock.get "version") = true)
    (resolved : resolveSpec ctx name (lock.get "version") = .ok spec)
    (preferred : truthy (lock.get "integrity") = true ∨ spec.type = "git") :
    spec? ctx name lock = some spec := by
  rcases preferred with h | h
  · simp [spec?,program,run,Check.test,Key.label,present,resolved,h,bind,Except.bind]
  · cases e : truthy (lock.get "integrity") <;>
      simp [spec?,program,run,Check.test,Key.label,present,resolved,h,e,bind,Except.bind]

theorem invalid_version {error : Spec.Error}
    (present : truthy (lock.get "version") = true)
    (invalid : resolveSpec ctx name (lock.get "version") = .error error) :
    spec? ctx name lock = none := by
  simp [spec?,program,run,Check.test,Key.label,present,invalid,bind,Except.bind,Except.toOption]

theorem retry_version {error : Spec.Error}
    (failed : run ctx name lock none program = .error error) :
    spec? ctx name lock = (resolveSpec ctx name (lock.get "version")).toOption := by
  simp [spec?,failed]

theorem resolved_only (noVersion : truthy (lock.get "version") = false)
    (noFrom : truthy (lock.get "from") = false)
    (present : truthy (lock.get "resolved") = true)
    (result : resolveSpec ctx name (lock.get "resolved") = .ok spec) :
    spec? ctx name lock = some spec := by
  simp [spec?,program,fromLegacy,last,run,Check.test,Key.label,noVersion,noFrom,present,result,bind,Except.bind]

end Vnpm.Api.ArbLockSpec
