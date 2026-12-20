import Vnpm.Commands.HelpSearch

namespace Vnpm.HelpSearch

theorem search_bound (terms : List String) (docs : List Document) :
    (search terms docs).length ≤ 10 := by
  simp [search, Nat.min_le_left]

theorem search_sound {terms : List String} {docs : List Document} {hit : Hit}
    (h : hit ∈ search terms docs) :
    ∃ d ∈ docs, hit = analyze terms d ∧ ∃ term ∈ terms, d.content.toLower.contains term.toLower := by
  have mem := List.mem_mergeSort.mp (List.mem_of_mem_take h)
  obtain ⟨d, hd, rfl⟩ := List.mem_map.mp mem
  obtain ⟨hd, relevant⟩ := List.mem_filter.mp hd
  exact ⟨d, hd, rfl, List.any_eq_true.mp relevant⟩

end Vnpm.HelpSearch
