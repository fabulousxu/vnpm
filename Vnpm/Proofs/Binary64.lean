import Vnpm.Data.Binary64

namespace Vnpm.Binary64

/-- For either rounding direction the absolute error is at most half a unit. -/
theorem nearest_half (n d : Nat) (positive : 0 < d) :
    2*n ≤ 2*(nearest n d*d) + d ∧ 2*(nearest n d*d) ≤ 2*n + d := by
  have split := Nat.mod_add_div n d
  rw [Nat.mul_comm d] at split
  have small := Nat.mod_lt n positive
  unfold nearest
  dsimp only
  split
  · simp only [Nat.add_mul, Nat.one_mul]
    omega
  · omega

theorem nearest_tie (n d : Nat) (tie : 2*(n % d) = d) :
    nearest n d % 2 = 0 := by
  unfold nearest
  dsimp only
  split <;> omega

theorem nearest_minimal (n d k : Nat) (positive : 0 < d) :
    (nearest n d * d : Int) - n ≤ Int.natAbs ((k * d : Int) - n) ∧
    (n : Int) - nearest n d * d ≤ Int.natAbs ((k * d : Int) - n) := by
  obtain ⟨low,high⟩ := nearest_half n d positive
  have bounds : (k*d : Nat) ≤ nearest n d*d - d ∨ k = nearest n d ∨
      nearest n d*d + d ≤ k*d := by
    rcases Nat.lt_trichotomy k (nearest n d) with h | h | h
    · have bound := Nat.mul_le_mul_right d h
      rw [Nat.succ_mul] at bound
      exact .inl (by omega)
    · exact .inr (.inl h)
    · exact .inr (.inr (by simpa only [Nat.succ_mul] using Nat.mul_le_mul_right d h))
  simp only [← Int.natCast_mul]
  rcases bounds with h | h | h
  · by_cases eq : nearest n d = 0
    · rw [eq] at h ⊢
      simp only [Nat.zero_mul] at h ⊢
      omega
    · have ge := Nat.mul_le_mul_right d (show 1 ≤ nearest n d by omega)
      rw [Nat.one_mul] at ge
      omega
  · rw [h]; omega
  · omega

namespace Window

def Contains (w : Window) (k p : Nat) :=
  w.lower ≤ k * 10 ^ p ∧ k * 10 ^ p ≤ w.upper

theorem ceil_iff (lower step k : Nat) (positive : 0 < step) :
    (lower + step - 1) / step ≤ k ↔ lower ≤ k * step := by
  rw [← Nat.lt_succ_iff, Nat.div_lt_iff_lt_mul positive, Nat.succ_mul]
  omega

theorem select_valid (w : Window) (p k : Nat) (ok : w.select p = some k) :
    w.Contains k p := by
  have pos : 0 < 10 ^ p := Nat.pow_pos (by decide)
  rw [Contains, ← ceil_iff _ _ _ pos, ← Nat.le_div_iff_mul_le pos]
  unfold select at ok
  dsimp only at ok
  split at ok
  · obtain rfl := Option.some.inj ok
    omega
  · contradiction

theorem select_none (w : Window) (p : Nat) :
    w.select p = none ↔ ∀ k, ¬w.Contains k p := by
  have pos : 0 < 10 ^ p := Nat.pow_pos (by decide)
  simp only [Contains, ← ceil_iff _ _ _ pos, ← Nat.le_div_iff_mul_le pos]
  unfold select
  dsimp only
  split
  · rename_i h
    exact iff_of_false (by simp) (fun all => all _ ⟨Nat.le_refl _, h⟩)
  · exact iff_of_true rfl (by intro k pair; omega)

def Coarsest (w : Window) (limit : Nat) (result : Nat × Nat) :=
  result.2 ≤ limit ∧ w.Contains result.1 result.2 ∧
    ∀ p, result.2 < p → p ≤ limit → ∀ k, ¬w.Contains k p

theorem choose_coarsest (w : Window) (limit : Nat)
    (valid : w.lower ≤ w.center ∧ w.center ≤ w.upper) :
    w.Coarsest limit (w.choose limit) := by
  induction limit with
  | zero =>
    refine ⟨Nat.le_refl _, by simpa [choose, Contains] using valid, ?_⟩
    intro p a b
    omega
  | succ p ih =>
    rw [choose]
    cases h : w.select (p + 1) with
    | some k =>
      change w.Coarsest _ (k,p + 1)
      exact ⟨Nat.le_refl _, select_valid w _ k h, by intro q a b; dsimp only at a; omega⟩
    | none =>
      refine ⟨Nat.le_succ_of_le ih.1, ih.2.1, ?_⟩
      intro q a b
      by_cases eq : q = p + 1
      · exact eq.symm ▸ (select_none w _).mp h
      · exact ih.2.2 q a (by omega)

end Window

theorem Number.shortest_grid (v : Number) :
    let w := v.window
    let cap := (toString w.upper).length
    w.Coarsest cap (w.choose cap) := by
  apply Window.choose_coarsest
  simp only [window]
  omega

theorem atScale_value (n p places : Nat) :
    (atScale n p places).mantissa.natAbs * 10 ^ places =
      n * 10 ^ p * 10 ^ (atScale n p places).exponent := by
  simp only [atScale, Int.ofNat_eq_natCast, Int.natAbs_natCast, Nat.mul_assoc, ← Nat.pow_add]
  rw [show p - places + places = p + (places - p) by omega]

/-- The cap comes from the decimal width of the upper endpoint. Beyond
    it even the first positive grid point would lie outside the interval. -/
theorem Number.no_coarser_grid (v : Number) :
    let w := v.window
    let result := w.choose (toString w.upper).length
    ∀ p, result.2 < p → ∀ k, 0 < k → ¬w.Contains k p := by
  intro w result p hp k positive valid
  by_cases within : p ≤ (toString w.upper).length
  · exact v.shortest_grid.2.2 p hp within k valid
  · have width : w.upper < 10 ^ (toString w.upper).length := by
      rw [Nat.toString_eq_repr]
      exact (Nat.length_repr_le_iff Nat.length_repr_pos).mp (Nat.le_refl _)
    have small := Nat.lt_of_lt_of_le width (Nat.pow_le_pow_right (by decide) (show _ ≤ p by omega))
    have ge := Nat.mul_le_mul_right (10 ^ p) positive
    rw [Nat.one_mul] at ge
    exact (Nat.not_lt_of_ge (Nat.le_trans ge valid.2)) small

/-- The decimal returned to the real configuration converter lies within
    the rounding interval, with the two scales aligned exactly. -/
theorem Number.shortest_within (v : Number) (nonzero : v.significand ≠ 0) :
    v.window.lower * 10 ^ v.shortest.exponent ≤
      v.shortest.mantissa.natAbs * 10 ^ v.window.places ∧
    v.shortest.mantissa.natAbs * 10 ^ v.window.places ≤
      v.window.upper * 10 ^ v.shortest.exponent := by
  have fits := v.shortest_grid.2.1
  unfold shortest
  rw [ite_eq_right nonzero]
  dsimp only
  rw [atScale_value]
  exact ⟨Nat.mul_le_mul_right _ fits.1, Nat.mul_le_mul_right _ fits.2⟩

theorem clamped_minimal (n step lo hi k : Nat) (positive : 0 < step)
    (allowed : lo ≤ k ∧ k ≤ hi) :
    let chosen := max lo (min hi (nearest n step))
    Int.natAbs ((chosen * step : Int) - n) ≤ Int.natAbs ((k * step : Int) - n) := by
  dsimp only
  obtain ⟨low,high⟩ := nearest_half n step positive
  simp only [← Int.natCast_mul]
  by_cases left : nearest n step < lo
  · rw [show max lo (min hi (nearest n step)) = lo by omega]
    have a := Nat.mul_le_mul_right step left
    rw [Nat.succ_mul] at a
    have b := Nat.mul_le_mul_right step allowed.1
    omega
  by_cases right : hi < nearest n step
  · rw [show max lo (min hi (nearest n step)) = hi by omega]
    have a := Nat.mul_le_mul_right step right
    rw [Nat.succ_mul] at a
    have b := Nat.mul_le_mul_right step allowed.2
    omega
  rw [show max lo (min hi (nearest n step)) = nearest n step by omega]
  have h := nearest_minimal n step k positive
  simp only [← Int.natCast_mul] at h
  omega

theorem Window.select_minimal (w : Window) (p k t : Nat) (ok : w.select p = some k)
    (valid : w.Contains t p) :
    Int.natAbs ((k * (10 ^ p : Nat) : Int) - w.center) ≤
      Int.natAbs ((t * (10 ^ p : Nat) : Int) - w.center) := by
  have pos : 0 < 10 ^ p := Nat.pow_pos (by decide)
  rw [Contains, ← ceil_iff _ _ _ pos, ← Nat.le_div_iff_mul_le pos] at valid
  unfold select at ok
  dsimp only at ok
  split at ok
  · obtain rfl := Option.some.inj ok
    exact clamped_minimal _ _ _ _ _ pos valid
  · contradiction

/-- A common positive power of two cancels when comparing two scaled ratios. -/
theorem rescale_lt (n d m : Nat) (e f : Int) (hle : f ≤ e) :
    n * 2 ^ (-f).toNat < d * 2 ^ f.toNat * m ↔
      n * 2 ^ (-e).toNat * 2 ^ (e-f).toNat < d * 2 ^ e.toNat * m := by
  have diff : (-f).toNat + e.toNat = (-e).toNat + ((e-f).toNat + f.toNat) := by omega
  have a : 0 < 2 ^ e.toNat := Nat.pow_pos (by decide)
  have b : 0 < 2 ^ f.toNat := Nat.pow_pos (by decide)
  rw [← Nat.mul_lt_mul_right a]
  conv => rhs; rw [← Nat.mul_lt_mul_right b]
  have lhs : n * 2 ^ (-f).toNat * 2 ^ e.toNat =
      n * 2 ^ (-e).toNat * 2 ^ (e-f).toNat * 2 ^ f.toNat := by
    simp only [Nat.mul_assoc, ← Nat.pow_add, diff, Nat.add_assoc]
  rw [lhs]
  have rhs : d * 2 ^ f.toNat * m * 2 ^ e.toNat = d * 2 ^ e.toNat * m * 2 ^ f.toNat := by
    ac_rfl
  rw [rhs]

theorem bin_bounds (n k : Nat) (hn : 0 < n) :
    2 ^ (n.log2 + k) ≤ n * 2 ^ k ∧ n * 2 ^ k < 2 ^ (n.log2 + k) * 2 := by
  rw [Nat.pow_add]
  refine ⟨Nat.mul_le_mul_right _ (Nat.log2_self_le (by omega)), ?_⟩
  have lt := Nat.mul_lt_mul_of_pos_right (Nat.lt_log2_self (n := n))
    (show 0 < 2 ^ k from Nat.pow_pos (by decide))
  rw [Nat.pow_succ, Nat.mul_right_comm] at lt
  exact lt

/-- The binary exponent brackets the actual rational input. -/
theorem order_bounds (n d : Nat) (hn : 0 < n) (hd : 0 < d) :
    let e := order n d
    d * 2 ^ e.toNat ≤ n * 2 ^ (-e).toNat ∧
    n * 2 ^ (-e).toNat < d * 2 ^ e.toNat * 2 := by
  let top := (n.log2 : Int) - d.log2
  have h := bin_bounds n (-top).toNat hn
  have j := bin_bounds d top.toNat hd
  rw [show n.log2 + (-top).toNat = d.log2 + top.toNat by unfold top; omega] at h
  by_cases small : n * 2 ^ (-top).toNat < d * 2 ^ top.toNat
  · have down : order n d = top - 1 := ite_eq_left small
    rw [down]
    dsimp only
    have dist : (top - (top - 1)).toNat = 1 := by omega
    constructor
    · apply Nat.le_of_not_lt
      intro bad
      have bad' := (rescale_lt n d 1 top (top-1) (by omega)).mp (by simpa using bad)
      rw [dist, Nat.pow_one, Nat.mul_one] at bad'
      omega
    · rw [rescale_lt n d 2 top (top-1) (by omega), dist, Nat.pow_one]
      exact Nat.mul_lt_mul_of_pos_right small (by decide)
  · have same : order n d = top := ite_eq_right small
    rw [same]
    dsimp only
    omega

theorem nearest_below (n d k : Nat) (lt : n < d*k) :
    nearest n d ≤ k := by
  have positive : 0 < d := by
    by_cases h : d = 0
    · simp [h] at lt
    · omega
  rw [Nat.mul_comm] at lt
  have small := (Nat.div_lt_iff_lt_mul positive).mpr lt
  unfold nearest
  dsimp only
  split <;> omega

theorem nearest_above (n d k : Nat) (positive : 0 < d) (le : d*k ≤ n) :
    k ≤ nearest n d := by
  rw [Nat.mul_comm] at le
  have large := (Nat.le_div_iff_mul_le positive).mpr le
  unfold nearest
  dsimp only
  split <;> omega

/-- Clamping at -1074 can reduce the number of bits in the significand.
    Elsewhere exactly 53 bits are filled, apart from a carry. -/
theorem scaled_bounds (n d : Nat) (hn : 0 < n) (hd : 0 < d) :
    let e := max (-1074) (order n d - 52)
    scaled n d e ≤ 2^53 ∧ (e = -1074 ∨ 2^52 ≤ scaled n d e) := by
  let top := order n d
  let e := max (-1074) (top - 52)
  obtain ⟨lo,hi⟩ := order_bounds n d hn hd
  change d * 2 ^ top.toNat ≤ n * 2 ^ (-top).toNat at lo
  change n * 2 ^ (-top).toNat < d * 2 ^ top.toNat * 2 at hi
  have den : 0 < d * 2 ^ e.toNat := Nat.mul_pos hd (Nat.pow_pos (by decide))
  change scaled n d e ≤ _ ∧ (e = _ ∨ _)
  constructor
  · apply nearest_below
    by_cases smaller : e ≤ top
    · rw [rescale_lt n d _ top e smaller]
      have span := Nat.pow_le_pow_right (show 2 > 0 by decide)
        (show (top-e).toNat ≤ 52 by unfold e; omega)
      have h := Nat.mul_le_mul_left (n * 2 ^ (-top).toNat) span
      omega
    · have one : n * 2 ^ (-e).toNat < d * 2 ^ e.toNat := by
        apply Nat.lt_of_not_ge
        intro big
        have two := Nat.pow_le_pow_right (show 2 > 0 by decide)
          (show 1 ≤ (e-top).toNat by omega)
        have h := Nat.mul_le_mul_left (n * 2 ^ (-e).toNat) two
        have low := (rescale_lt n d 2 e top (by omega)).mp hi
        omega
      omega
  · by_cases sub : e = -1074
    · exact .inl sub
    · right
      apply nearest_above _ _ _ den
      have exp : e = top - 52 := by unfold e at *; omega
      apply Nat.le_of_not_lt
      intro bad
      have small := (rescale_lt n d (2^52) top e (by omega)).mp bad
      rw [show (top-e).toNat = 52 by omega] at small
      omega

def Number.InRange (v : Number) :=
  -1074 ≤ v.power ∧ v.power ≤ 971 ∧ v.significand < 2^53 ∧
    (v.power = -1074 ∨ 2^52 ≤ v.significand)

theorem round_finite (n d : Nat) (hd : 0 < d) (v : Number) (ok : round n d = some v) :
    v.InRange := by
  unfold round at ok
  split at ok
  · obtain rfl := Option.some.inj ok
    unfold Number.InRange
    decide
  · rename_i hn
    let e := max (-1074) (order n d - 52)
    let m := scaled n d e
    have bounds : m ≤ 2^53 ∧ (e = -1074 ∨ 2^52 ≤ m) := scaled_bounds n d (by omega) hd
    have low : -1074 ≤ e := by unfold e; omega
    change normalize m e = some v at ok
    by_cases carry : m = 2^53
    · simp only [normalize, carry, ↓reduceIte] at ok
      split at ok
      · contradiction
      · obtain rfl := Option.some.inj ok
        simp only [Number.InRange]
        omega
    · simp only [normalize, carry, ↓reduceIte] at ok
      split at ok
      · contradiction
      · obtain rfl := Option.some.inj ok
        simp only [Number.InRange]
        omega

theorem round_overflow_iff (n d : Nat) (hn : 0 < n) :
    let e := max (-1074) (order n d - 52)
    round n d = none ↔ 971 < e ∨ (e = 971 ∧ scaled n d e = 2^53) := by
  intro e
  rw [round, ite_eq_right (by omega : ¬n = 0)]
  change normalize (scaled n d e) e = none ↔ _
  unfold normalize
  by_cases carry : scaled n d e = 2^53 <;> simp [carry] <;> omega

/-- Spell out both tie policies and the half-size lower gap at an exact
    power of two above the smallest normal. No assumptions on the candidate. -/
theorem Number.window_iff (v : Number) (positive : 0 < v.significand) (k p : Nat) :
    let unit := 5 ^ (2 - v.power).toNat * 2 ^ (v.power - 2).toNat
    let left := if v.significand = 2 ^ 52 ∧ v.power > -1074 then unit else 2 * unit
    let x := k * 10 ^ p
    v.window.Contains k p ↔
      if v.significand % 2 = 0 then
        v.window.center ≤ x + left ∧ x ≤ v.window.center + 2 * unit
      else v.window.center < x + left ∧ x < v.window.center + 2 * unit := by
  intro unit left x
  have pos : 0 < unit :=
    Nat.mul_pos (Nat.pow_pos (by decide)) (Nat.pow_pos (by decide))
  have posLeft : 0 < left := by unfold left; split <;> omega
  change (v.window.center - (left - v.significand % 2) ≤ x ∧
    x ≤ v.window.center + (2 * unit - v.significand % 2)) ↔ _
  have large : 4 * unit ≤ v.window.center := by
    have bound := Nat.mul_le_mul_right unit (show 4 ≤ 4 * v.significand by omega)
    exact bound
  split <;> omega

theorem Number.center_value (v : Number) :
    v.window.center * 2 ^ (-v.power).toNat =
      v.significand * 2 ^ v.power.toNat * 10 ^ v.window.places := by
  have exponent : 2 + (v.power - 2).toNat + (-v.power).toNat =
      v.power.toNat + (2 - v.power).toNat := by omega
  simp only [window]
  rw [show 10 = 2 * 5 by decide, Nat.mul_pow]
  have combined : (4 : Nat) * 2 ^ (v.power - 2).toNat * 2 ^ (-v.power).toNat =
      2 ^ v.power.toNat * 2 ^ (2 - v.power).toNat := by
    rw [show 4 = 2^2 by decide, ← Nat.pow_add, ← Nat.pow_add, exponent, Nat.pow_add]
  calc
    _ = v.significand * 5 ^ (2 - v.power).toNat *
        (4 * 2 ^ (v.power - 2).toNat * 2 ^ (-v.power).toNat) := by ac_rfl
    _ = _ := by rw [combined]; ac_rfl

theorem decimal_small_integer (n : Nat) (exact : n < 2^53) :
    decimal n 0 = some (.fromInt n) := by
  by_cases zero : n = 0
  · subst n; rfl
  · simp [decimal, zero, exact]

theorem decimal_large_exponent (m : Nat) (power : Int) (positive : 0 < m)
    (huge : 309 < power) : decimal m power = none := by
  unfold decimal
  rw [ite_eq_right (by omega : ¬m = 0), ite_eq_right (by omega : ¬(power = 0 ∧ m < 2^53))]
  exact ite_eq_left (by omega)

theorem decimal_tiny_exponent (m : Nat) (power : Int)
    (tiny : ((toString m).length : Int) + power < -323) : decimal m power = some 0 := by
  by_cases zero : m = 0
  · simp [decimal, zero]
  have small : ((toString m).length : Int) + power ≤ 309 := by omega
  unfold decimal
  rw [ite_eq_right zero, ite_eq_right (by omega : ¬(power = 0 ∧ m < 2^53))]
  dsimp only
  rw [ite_eq_right (by omega : ¬((toString m).length : Int) + power > 309), ite_eq_left tiny]

end Vnpm.Binary64
