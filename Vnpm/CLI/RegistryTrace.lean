import Vnpm.CLI.Trace
import Vnpm.Registry.Http

namespace Vnpm.CLI.Trace

open Config Registry.Http

/-- Apply trace filtering to each raw argument or registry field before
    constructing a diagnostic line. -/
def registryField (s : String) : String :=
  if safeValue s && !sensitive s then redact s else "***"

/-- Only the original listing, public lookup or revision URL is eligible
    for the diagnostic. Check individual parts before URL escaping. -/
def registryPath (base component url : String) (revision : Option String := none) : String :=
  if safeUrl url && !url.contains '?' && !url.contains '#' &&
      !sensitive base && !sensitive component && !revision.any sensitive &&
      safeValue base && safeValue component && revision.all safeValue
    then url else "***"

theorem hidden_registry_path (base part url : String) (rev : Option String)
    (hidden : sensitive base = true ∨ sensitive part = true ∨ rev.any sensitive = true) :
    registryPath base part url rev = "***" := by
  rcases hidden with h | h | h <;> simp [registryPath,h]

theorem visible_registry_path (base part url : String) (rev : Option String)
    (visible : registryPath base part url rev ≠ "***") :
    registryPath base part url rev = url ∧ safeUrl url ∧ url.contains '?' = false ∧
      url.contains '#' = false ∧ safeValue base ∧ safeValue part ∧ rev.all safeValue := by
  unfold registryPath at visible ⊢
  split at visible
  · rename_i h
    rw [ite_eq_left h]
    simp only [Bool.and_eq_true, Bool.not_eq_true'] at h
    grind
  · contradiction

end Vnpm.CLI.Trace
