import Vnpm.Config.Layers

namespace Vnpm.Config.Layers

/-- A selected value comes from its reported source. Every higher layer lacks that key. -/
theorem select_sound {cfg : Layers} {key : String} {source : Source} {value : Value}
    {order : List Source} (h : cfg.selectFrom key order = some (source, value)) :
    cfg.read source key = some value ∧
    ∃ higher lower, order = higher ++ source :: lower ∧
      ∀ s ∈ higher, cfg.read s key = none := by
  induction order with
  | nil => contradiction
  | cons head tail ih =>
    rw [selectFrom] at h
    split at h
    · rename_i found
      cases h
      exact ⟨found, [], tail, rfl, by simp⟩
    · rename_i missing
      obtain ⟨found, higher, lower, eq, absent⟩ := ih h
      refine ⟨found, head :: higher, lower, by simp [eq], ?_⟩
      intro s hs
      rcases List.mem_cons.mp hs with rfl | member
      · exact missing
      · exact absent s member

/-- A binding with no higher override wins regardless of every lower binding. -/
theorem select_complete {cfg : Layers} {key : String} {source : Source} {value : Value}
    (higher lower : List Source) (found : cfg.read source key = some value)
    (absent : ∀ s ∈ higher, cfg.read s key = none) :
    cfg.selectFrom key (higher ++ source :: lower) = some (source, value) := by
  induction higher with
  | nil => simp [selectFrom, found]
  | cons head tail ih =>
    rw [List.cons_append, selectFrom, absent head (by simp)]
    exact ih fun s hs => absent s (by simp [hs])

/-- Characterization of the actual seven-layer lookup, including explicit false and null. -/
theorem find_iff (cfg : Layers) (key : String) (source : Source) (value : Value) :
    cfg.find key = some (source, value) ↔
    cfg.read source key = some value ∧
    ∃ higher lower, priority = higher ++ source :: lower ∧
      ∀ s ∈ higher, cfg.read s key = none := by
  constructor
  · exact select_sound
  · rintro ⟨found, higher, lower, order, absent⟩
    rw [find, order]
    exact select_complete higher lower found absent

theorem select_none_iff (cfg : Layers) (key : String) (order : List Source) :
    cfg.selectFrom key order = none ↔ ∀ s ∈ order, cfg.read s key = none := by
  induction order with
  | nil => simp [selectFrom]
  | cons head tail ih =>
    cases h : cfg.read head key <;> simp [selectFrom, h, ih]

end Vnpm.Config.Layers
