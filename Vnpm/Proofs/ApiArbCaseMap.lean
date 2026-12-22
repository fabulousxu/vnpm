import Vnpm.Api.ArbCaseMap

namespace Vnpm.Api.ArbCaseMap

theorem unit_iff (u : Nat) : u ∈ units ↔ u < 128 ∧ (u < 65 ∨ 90 < u) := by
  simp [units,simple]

theorem table_iff (u : Nat) : Json.num u ∈ table ↔ u < 128 ∧ (u < 65 ∨ 90 < u) := by
  rw [← unit_iff]
  constructor
  · intro h
    obtain ⟨n,mem,e⟩ := List.mem_map.mp h
    have same := congrArg Decimal.mantissa (Json.num.inj e)
    change Int.ofNat n = Int.ofNat u at same
    rwa [← Int.ofNat.inj same]
  · intro h
    exact List.mem_map.mpr ⟨u,h,rfl⟩

theorem exact_entries (j : Json) (mem : j ∈ table) :
    ∃ n : Nat, j = .num n ∧ n < 128 ∧ (n < 65 ∨ 90 < n) := by
  obtain ⟨n,h,rfl⟩ := List.mem_map.mp mem
  exact ⟨n,rfl,(unit_iff _).mp h⟩

theorem unchanged_ascii (u : Nat) (ascii : u < 128) (notUpper : ¬ (65 ≤ u ∧ u ≤ 90)) :
    Json.num u ∈ table := by rw [table_iff]; omega

theorem fold_uppercase (u : Nat) (start : 65 ≤ u) (stop : u ≤ 90) :
    Json.num u ∉ table := by rw [table_iff]; omega

theorem fold_unicode (u : Nat) (nonascii : 128 ≤ u) :
    Json.num u ∉ table := by rw [table_iff]; omega

theorem table_length : table.length = 102 := by
  rw [table,List.length_map]
  decide

theorem accepted (j value : Json) :
    plan j = .ok value ↔ j = .null ∧ value = .arr [.str "NFKD",.arr table] := by
  cases j <;> simp [plan,eq_comm]

end Vnpm.Api.ArbCaseMap
