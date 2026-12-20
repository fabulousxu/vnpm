import Vnpm.Patch.Rebase

namespace Vnpm.Patch.Rebase

open Selection Resolver.Patches Install.Extract

theorem distinct (rules : List Selector) (prior : Selector) (base : String) (r : Release)
    (ok : validate rules prior base r = .ok ()) :
    r.version ≠ base ∧ occupied rules prior r = false := by
  unfold validate at ok
  split at ok
  · contradiction
  · split at ok
    · contradiction
    · simp_all

theorem no_collision (rules : List Selector) (prior : Selector) (base : String) (r : Release)
    (ok : validate rules prior base r = .ok ()) (other : Selector) (mem : other ∈ rules)
    (present : Package.Update.truthy other.path = true) (same : other.key = r.key) :
    prior.key = r.key := by
  have clear := (distinct _ _ _ _ ok).2
  have taken : rules.any (fun s => s.key == r.key && Package.Update.truthy s.path) = true :=
    List.any_eq_true.mpr ⟨other,mem,by simp [same,present]⟩
  simp [occupied,taken] at clear
  exact clear.symm

theorem excludes_git (base next : Array Member) (allowed : importable base next = true)
    (file : Member) (mem : file ∈ base ∨ file ∈ next) (part : String) (inPath : part ∈ file.path.parts) :
    part.toLower ≠ ".git" := by
  simp only [importable,Bool.and_eq_true,Array.all_eq_true] at allowed
  have h : usable file = true := by
    rcases mem with h | h
    · obtain ⟨i,hi,rfl⟩ := Array.mem_iff_getElem.mp h
      exact allowed.1 i hi
    · obtain ⟨i,hi,rfl⟩ := Array.mem_iff_getElem.mp h
      exact allowed.2 i hi
  simpa using List.all_eq_true.mp h part inPath

end Vnpm.Patch.Rebase
