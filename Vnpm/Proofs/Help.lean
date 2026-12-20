import Vnpm.Commands.Help

namespace Vnpm.Help

theorem select_lowest {sect : Option String} {raw : String} {pages : List Page} {p : Page}
    (h : select sect raw pages = some p) :
    p ∈ pages ∧ eligible sect (topic raw) p ∧
      ∀ q ∈ pages, eligible sect (topic raw) q → p.number ≤ q.number := by
  let choices := (pages.filter (eligible sect (topic raw))).mergeSort (fun p q => p.path <= q.path)
  have ordered := List.pairwise_mergeSort (le := sectionOrder)
    (by intro a b c hab hbc; simp [sectionOrder] at *; omega)
    (by intro a b; simp [sectionOrder]; omega) choices
  change (choices.mergeSort sectionOrder).head? = some p at h
  have member := List.mem_mergeSort.mp (List.mem_of_mem_head? h)
  obtain ⟨hp, selected⟩ := List.mem_filter.mp (List.mem_mergeSort.mp member)
  refine ⟨hp, selected, ?_⟩
  intro q hq matchq
  have mem : q ∈ choices.mergeSort sectionOrder :=
    List.mem_mergeSort.mpr (List.mem_mergeSort.mpr (List.mem_filter.mpr ⟨hq, matchq⟩))
  obtain ⟨rest, hsort⟩ := List.head?_eq_some_iff.mp h
  rw [hsort] at ordered mem
  rcases List.mem_cons.mp mem with rfl | htail
  · exact Nat.le_refl _
  · exact of_decide_eq_true ((List.pairwise_cons.mp ordered).1 q htail)

theorem disabled_browser_prints {cfg : Config.Layers} (root : String) (page : Page)
    (view : cfg.string "viewer" = "browser") (disabled : cfg.get "browser" = some (.flag false)) :
    viewer cfg root page = .print (uri root page) := by
  simp [viewer, view, disabled]
  rfl

end Vnpm.Help
