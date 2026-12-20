import Vnpm.Graph.Location

namespace Vnpm.Graph.Location

variable {α : Type} {lookup : String → Option α}

theorem first_sound {loc : String} {value : α} {paths : List String}
    (h : first? lookup paths = some (loc, value)) :
    lookup loc = some value ∧
      ∃ near far, paths = near ++ loc :: far ∧ ∀ earlier ∈ near, lookup earlier = none := by
  induction paths with
  | nil => contradiction
  | cons head tail ih =>
    rw [first?] at h
    split at h
    · rename_i found
      cases h
      exact ⟨found, [], tail, rfl, by simp⟩
    · rename_i missing
      obtain ⟨found, near, far, eq, absent⟩ := ih h
      refine ⟨found, head :: near, far, by simp [eq], ?_⟩
      intro s hs
      rcases List.mem_cons.mp hs with rfl | member
      · exact missing
      · exact absent s member

theorem first_complete (near far : List String) {loc : String} {value : α}
    (found : lookup loc = some value) (absent : ∀ earlier ∈ near, lookup earlier = none) :
    first? lookup (near ++ loc :: far) = some (loc, value) := by
  induction near with
  | nil => simp [first?, found]
  | cons head tail ih =>
    rw [List.cons_append, first?, absent head (by simp)]
    exact ih fun s hs => absent s (by simp [hs])

theorem resolve_iff (parents : List String) (name loc : String) (value : α) :
    resolve? lookup parents name = some (loc, value) ↔
      lookup loc = some value ∧ ∃ near far,
        parents.map (dependency · name) = near ++ loc :: far ∧
          ∀ earlier ∈ near, lookup earlier = none := by
  constructor
  · exact first_sound
  · rintro ⟨found, near, far, eq, absent⟩
    rw [resolve?, eq]
    exact first_complete near far found absent

theorem first_none (paths : List String) :
    first? lookup paths = none ↔ ∀ loc ∈ paths, lookup loc = none := by
  induction paths with
  | nil => simp [first?]
  | cons head tail ih => cases h : lookup head <;> simp [first?, h, ih]

theorem resolve_none (parents : List String) (name : String) :
    resolve? lookup parents name = none ↔
      ∀ p ∈ parents, lookup (dependency p name) = none := by
  simp [resolve?, first_none]

end Vnpm.Graph.Location
