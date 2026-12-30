import Vnpm.Data.ManifestJson
import Vnpm.Proofs.Binary64

namespace Vnpm.ManifestJson

def accumulate (n : Nat) (c : Char) := 10 * n + (c.toNat - '0'.toNat)

theorem fold_saturated (limit n : Nat) (chars : List Char) :
    chars.foldl (append limit) (min limit n) = min limit (chars.foldl accumulate n) := by
  induction chars generalizing n with
  | nil => rfl
  | cons c cs ih =>
    have step : append limit (min limit n) c = min limit (accumulate n c) := by
      unfold append accumulate
      omega
    simpa only [List.foldl_cons, step] using ih (accumulate n c)

theorem exponent_eq (v : Decimal) (text : String) :
    exponent v text = min (bound v) (text.toList.foldl accumulate 0) := by
  simpa [exponent] using fold_saturated (bound v) 0 text.toList

theorem project_large (v : Decimal) (p : Nat) (huge : bound v ≤ p) :
    project v false p = if v.mantissa = 0 then .num 0 else .null := by
  dsimp [bound] at huge
  by_cases zero : v.mantissa = 0
  · simp [project, zero, Binary64.decimal]
  · have pos : v.mantissa.natAbs > 0 := by omega
    simp [project, zero, Binary64.decimal_large_exponent _ _ pos
      (show 309 < (p : Int) - v.exponent by omega)]

theorem project_tiny (v : Decimal) (p : Nat) (tiny : bound v ≤ p) :
    project v true p = .num 0 := by
  dsimp [bound] at tiny
  have h : ((toString v.mantissa.natAbs).length : Int) + (-(p : Int) - v.exponent) < -323 := by omega
  simp only [project, ↓reduceIte, Binary64.decimal_tiny_exponent _ _ h]
  split <;> rfl

/-- Saturate the parser's exponent accumulator without changing either
    rounding branch, including a zero coefficient and underflow. -/
theorem exponent_exact (v : Decimal) (sign : Bool) (text : String) :
    project v sign (exponent v text) = project v sign (text.toList.foldl accumulate 0) := by
  rw [exponent_eq]
  generalize text.toList.foldl accumulate 0 = p
  rcases Nat.le_total p (bound v) with le | ge
  · rw [Nat.min_eq_right le]
  rw [Nat.min_eq_left ge]
  cases sign
  · rw [project_large _ _ (Nat.le_refl _), project_large _ _ ge]
  · rw [project_tiny _ _ (Nat.le_refl _), project_tiny _ _ ge]

theorem integer_exact (n : Int) (small : n.natAbs < 2^53) :
    project (.fromInt n) false 0 = .num (.fromInt n) := by
  simp [project, Decimal.fromInt, Binary64.decimal_small_integer _ small]
  cases n with
  | ofNat _ => rfl
  | negSucc k => simp [show Int.negSucc k < 0 by omega]; rfl

end Vnpm.ManifestJson
