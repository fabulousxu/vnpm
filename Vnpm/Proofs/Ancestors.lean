import Vnpm.Graph.Ancestors

namespace Vnpm.Graph.Ancestors

theorem nearest (present : String → Bool) (root path parent : String) :
    first present root path = some parent ↔ present parent = true ∧
      ∃ before after, directories root path = before ++ parent :: after ∧
        ∀ p ∈ before, present p = false := by
  simp [first, List.find?_eq_some_iff_append]

theorem absent (present : String → Bool) (root path : String) :
    first present root path = none ↔ ∀ p ∈ directories root path, present p = false := by
  simp [first, List.find?_eq_none]

end Vnpm.Graph.Ancestors
