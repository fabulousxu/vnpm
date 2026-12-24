import Vnpm.Data.FilePattern

namespace Vnpm.Brace

theorem starts_at (a b : Int) (step : Nat) : point a b step 0 = a := by
  simp [point]

theorem in_range_iff (a b : Int) (step i : Nat) (positive : 0 < step) :
    i < count a b step ↔ i * step ≤ (a-b).natAbs := by
  rw [count,Nat.lt_succ_iff,Nat.le_div_iff_mul_le positive]

theorem bounded_point (a b : Int) (step i : Nat) (positive : 0 < step)
    (h : i < count a b step) :
    min a b ≤ point a b step i ∧ point a b step i ≤ max a b := by
  have bounded := (in_range_iff a b step i positive).mp h
  simp only [point,Int.ofNat_eq_natCast]
  split <;> omega

theorem first_past (a b : Int) (step : Nat) (positive : 0 < step) :
    let x := point a b step (count a b step)
    (a ≤ b → b < x) ∧ (b < a → x < b) := by
  have next := mt (in_range_iff a b step (count a b step) positive).mpr (Nat.lt_irrefl _)
  simp only [point,Int.ofNat_eq_natCast]
  split <;> omega

theorem step_distance (a b : Int) (step i : Nat) :
    (point a b step (i+1) - point a b step i).natAbs = step := by
  simp only [point,Int.ofNat_eq_natCast,Nat.succ_mul]
  split <;> omega

theorem distinct (a b : Int) (step i j : Nat) (positive : 0 < step) (lt : i < j) :
    point a b step i ≠ point a b step j := by
  have increase := Nat.mul_lt_mul_of_pos_right lt positive
  simp only [point,Int.ofNat_eq_natCast]
  split <;> omega

end Vnpm.Brace

namespace Vnpm.FilePattern

theorem no_braces (s : String) (plain : s.contains '{' = false) :
    alternatives s = [s] := by
  simp [alternatives, plain]

theorem compiled_from_alternative (s : String) (dot nocase base : Bool) (p : Pattern)
    (hp : p ∈ compile s dot nocase base) :
    ∃ a ∈ alternatives s,
      p.parts = (parts (if nocase then a.toLower else a)).map component ∧
      p.dot = dot ∧ p.nocase = nocase := by
  obtain ⟨a,mem,rfl⟩ := List.mem_map.mp hp
  exact ⟨a,mem,rfl,rfl,rfl⟩

end Vnpm.FilePattern
