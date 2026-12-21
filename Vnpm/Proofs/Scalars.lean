import Vnpm.Data.Decimal
import Vnpm.Data.Escape

namespace Vnpm.Decimal

theorem beyond_width {x : Int} {k : Nat} (wide : x.natAbs.log2 < k) :
    (x.natAbs : Int) < 10 ^ k := by
  have h := Nat.lt_of_lt_of_le (Nat.lt_log2_self (n := x.natAbs))
    (Nat.pow_le_pow_right (by decide : 2 > 0) wide)
  have ten := Nat.lt_of_lt_of_le h (Nat.pow_le_pow_left (by decide : 2 ≤ 10) k)
  simpa [Int.natCast_pow] using Int.ofNat_lt.mpr ten

theorem belowScaled_exact (x y : Int) (k : Nat) :
    belowScaled x y k = true ↔ x < y * 10 ^ k := by
  unfold belowScaled
  split
  · rename_i h
    simp [beq_iff_eq.mp h]
  split
  · rename_i nz wide
    have small := beyond_width wide
    have nz' : y ≠ 0 := by simpa using nz
    have pos : 0 < (10 : Int) ^ k := Int.pow_pos (by decide)
    simp only [decide_eq_true_eq]
    by_cases hy : 0 < y
    · have larger := Int.mul_le_mul_of_nonneg_right (show (1 : Int) ≤ y by omega) (Int.le_of_lt pos)
      rw [Int.one_mul] at larger
      omega
    · have smaller := Int.mul_le_mul_of_nonneg_right (show y ≤ (-1 : Int) by omega) (Int.le_of_lt pos)
      rw [Int.neg_mul,Int.one_mul] at smaller
      omega
  · simp

theorem divide_exact (x : Int) (k : Nat) : divide x k = x / 10 ^ k := by
  unfold divide
  split
  · rename_i wide
    have h := beyond_width wide
    split
    · exact (Int.ediv_eq_neg_one_of_neg_of_le (by omega) (by omega)).symm
    · exact (Int.ediv_eq_zero_of_lt (by omega) (by omega)).symm
  · rfl

private theorem align (x y : Int) {e f : Nat} (h : f ≤ e) :
    belowScaled x y (e - f) = true ↔ x * 10 ^ f < y * 10 ^ e := by
  rw [belowScaled_exact]
  have scale : (10 : Int) ^ e = 10 ^ (e - f) * 10 ^ f := by
    rw [← Int.pow_add, Nat.sub_add_cancel h]
  rw [scale, ← Int.mul_assoc, Int.mul_lt_mul_right (Int.pow_pos (by decide))]

/-- Both branches of the comparison used by lockfile version selection
    implement exact cross multiplication, including arbitrary signed inputs. -/
theorem lt_exact (x y : Decimal) :
    x < y ↔ x.mantissa * 10 ^ y.exponent < y.mantissa * 10 ^ x.exponent := by
  change lt x y = true ↔ _
  unfold lt
  split
  · exact align _ _ (by assumption)
  · rw [align _ _ (by omega), Int.neg_mul, Int.neg_mul, Int.neg_lt_neg_iff]

theorem shift_right (n : Decimal) (k : Nat) (v : Decimal) :
    shift n true k = some v ↔
    v.mantissa = n.mantissa ∧ v.exponent = n.exponent + k := by
  cases v
  simp [shift,eq_comm]

theorem positive_limit (n : Decimal) (k : Nat) :
    shift n false k = none ↔ 100000 < k := by
  simp [shift]

theorem shift_left {n v : Decimal} {k : Nat} (ok : shift n false k = some v) :
    v.mantissa * 10 ^ n.exponent = n.mantissa * 10 ^ k * 10 ^ v.exponent := by
  simp only [shift, Bool.false_eq_true, ite_false] at ok
  split at ok
  · contradiction
  simp only [Option.some.injEq] at ok
  subst v
  simp only [Int.mul_assoc, ← Int.pow_add]
  rw [show k - n.exponent + n.exponent = k + (n.exponent - k) by omega]

end Vnpm.Decimal

namespace Vnpm.Escape

theorem pair_exists (hi lo : Nat) :
    (scalar hi lo).isSome = true ↔
    0xd800 ≤ hi ∧ hi < 0xdc00 ∧ 0xdc00 ≤ lo ∧ lo < 0xe000 := by
  unfold scalar
  split <;> simp_all

theorem pair_bounds {hi lo code : Nat} (h : scalar hi lo = some code) :
    0x10000 ≤ code ∧ code ≤ 0x10ffff := by
  unfold scalar at h
  split at h <;> simp_all <;> omega

theorem pair_unique {a b c d code : Nat}
    (x : scalar a b = some code) (y : scalar c d = some code) :
    a = c ∧ b = d := by
  unfold scalar at x y
  split at x <;> split at y <;> simp_all <;> omega

end Vnpm.Escape
