import Vnpm.Commands.Completion
import Vnpm.Proofs.Command

namespace Vnpm.Completion

theorem filter_iff {item fragment : String} {values : List String} :
    item ∈ filter fragment values ↔ item ∈ values ∧ item.startsWith fragment := by
  simp [filter]

theorem command_source {fragment result : String} (h : result ∈ commands fragment) :
    result ∈ names ∨ result ∈ CLI.catalog.map CLI.Command.name := by
  simp only [commands] at h
  split at h
  · rename_i target heq
    have htarget : target ∈ ([target] : List String) := List.mem_singleton_self _
    rw [← heq] at htarget
    obtain ⟨raw, _, hr⟩ := List.mem_filterMap.mp (List.mem_eraseDups.mp htarget)
    obtain rfl := List.mem_singleton.mp h
    exact .inr (CLI.resolve_mem hr)
  · exact .inl (List.mem_filter.mp h).1

theorem installed_source (name : String) (locals globals : List String) (global : Bool) :
    name ∈ installed global locals globals ↔
    (if global then name ∈ globals else
      name ∈ locals ∨ ∃ n ∈ globals, n ++ " -g" = name) := by
  cases global <;> simp [installed]

end Vnpm.Completion
