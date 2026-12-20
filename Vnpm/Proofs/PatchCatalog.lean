import Vnpm.Patch.Catalog

namespace Vnpm.Patch.Catalog

open Package Resolver.Patches

theorem remove_exactly (rules : List Selector) (spec : Spec.Result) (s : Selector) :
    s ∈ (remove rules spec).removed ↔ s ∈ rules ∧ selected spec s = true := by
  simp [remove]

theorem kept (rules : List Selector) (spec : Spec.Result) (s : Selector) :
    s ∈ (remove rules spec).keep ↔ s ∈ rules ∧ selected spec s = false := by
  simp [remove]

theorem shared_file (c : Change) (s other : Selector) (live : other ∈ c.keep)
    (same : other.path = s.path) : s ∉ c.orphaned := by
  intro mem
  have diff := List.all_eq_true.mp (List.mem_filter.mp mem).2 other live
  simp [same] at diff

theorem version_requested (spec : Spec.Result) (s : Selector) (v : String)
    (one : requested spec = some v) (found : selected spec s = true) :
    spec.request.name = some s.name ∧ s.spec = some v := by
  simpa [selected,one] using found

theorem file_scope (root path rel : String) (ok : relative root path = some rel) :
    Archive.safePath (rel.splitOn "/") = true ∧ rel.toLower ≠ "package.json" ∧ rel.toLower ≠ "package-lock.json" := by
  have safe : permitted rel = true := by
    simp only [relative] at ok
    split at ok <;> simp_all
  simp [permitted] at safe
  grind

end Vnpm.Patch.Catalog
