import Vnpm.CLI.Suggest

namespace Vnpm.CLI.Suggest

theorem best_limit (raw : String) (pkg : Json) : (best raw pkg).length ≤ 3 := by
  simp [best, Nat.min_le_left]

theorem best_sound {raw : String} {pkg : Json} {c : Candidate} (h : c ∈ best raw pkg) :
    c ∈ candidates raw pkg ∧
      distance (Utf16.units raw) (Utf16.units c.key) * 5 < (Utf16.units raw).length * 2 := by
  have h' := List.mem_filter.mp (List.mem_of_mem_take h)
  exact ⟨h'.1, of_decide_eq_true (Bool.and_eq_true_iff.mp h'.2).2⟩

end Vnpm.CLI.Suggest
