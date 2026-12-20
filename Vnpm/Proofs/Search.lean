import Vnpm.Registry.Search

namespace Vnpm.Registry.Search

theorem terms_iff (args : List String) (s : String) : s ∈ terms args ↔
    (∃ arg ∈ args, arg.toLower = s) ∧ s ≠ "" := by
  simp [terms]

theorem filter_iff (pkg : Json) (patterns : List Exclusion) (packages : List Json) :
    pkg ∈ filter patterns packages ↔
      pkg ∈ packages ∧ ∀ p ∈ patterns, excluded (words pkg) p = false := by
  simp [filter]

theorem no_exclusions (packages : List Json) : filter [] packages = packages := by
  simp [filter]

theorem preserve_order (patterns : List Exclusion) (packages : List Json) :
    (filter patterns packages).Sublist packages :=
  List.filter_sublist

theorem literal_excluded (pkg : Json) (patterns : List Exclusion) (packages : List Json)
    (term : String) (applies : .literal term ∈ patterns) (found : (words pkg).contains term = true) :
    pkg ∉ filter patterns packages := by
  intro mem
  have h := ((filter_iff _ _ _).mp mem).2 _ applies
  simp [excluded, found] at h

end Vnpm.Registry.Search
