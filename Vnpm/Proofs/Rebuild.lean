import Vnpm.Install.Rebuild

namespace Vnpm.Install.Rebuild

open Package Graph

theorem bundled_excluded (t : Tree) (specs : List Spec.Result) (n : Node) (owner : String)
    (bundled : Bundle.bundler t n.location = some owner) : named t specs n = false := by
  simp [named, bundled]

theorem named_has_match (t : Tree) (specs : List Spec.Result) (n : Node)
    (selected : named t specs n = true) :
    ∃ spec ∈ specs, applies spec n = true := by
  simp only [named, Bool.and_eq_true] at selected
  exact List.any_eq_true.mp selected.2

theorem directory_exact (spec : Spec.Result) (n : Node)
    (dir : spec.type = "directory") : applies spec n = true ↔ spec.fetch? = some n.path := by
  simp [applies, dir]

theorem named_same (spec : Spec.Result) (n : Node)
    (ordinary : spec.type ≠ "directory") (h : applies spec n = true) :
    spec.request.name = some n.name := by
  by_cases bad : spec.request.name = some n.name
  · exact bad
  simp [applies, ordinary, bad] at h

end Vnpm.Install.Rebuild
