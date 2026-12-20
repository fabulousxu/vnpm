import Vnpm.Package.DevEngines

namespace Vnpm.Package.DevEngines

theorem rejected (engine : String) (current required : Json) (results : List (Option String)) :
    (finding engine current required results).isSome ↔
      results ≠ [] ∧ ∀ x ∈ results, x ≠ none := by
  simp [finding]
  grind

theorem last_policy {engine : String} {actual required last : Json} {results : List (Option String)}
    {f : Finding} (eq : (alternatives required).getLast? = some last)
    (h : finding engine actual required results = some f) :
    f.level = severity last ∧ f.messages = results.filterMap id := by
  unfold finding at h
  split at h
  · contradiction
  · cases h; simp [eq]

theorem blocked_iff (fs : List Finding) (force : Bool) :
    (review fs force).blocked.isSome ↔ force = false ∧ ∃ f ∈ fs, f.level = .error := by
  cases force
  · simp [review]
  · simp [review]

theorem warnings (fs : List Finding) (force : Bool) (f : Finding) :
    f ∈ (review fs force).warnings ↔
      f ∈ fs ∧ (f.level = .warn ∨ force ∧ f.level = .error) := by
  cases force <;> cases h : f.level <;> simp [review,h]

end Vnpm.Package.DevEngines
