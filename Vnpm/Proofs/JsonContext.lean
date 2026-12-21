import Vnpm.Data.JsonContext
import Vnpm.Proofs.Scalars

namespace Vnpm.JsonContext

theorem window_length (xs : List Nat) (pos radius : Nat) :
    (window xs pos radius).length = min xs.length (pos + radius) - (pos - radius) := by
  simp [window]
  omega

theorem bounded (xs : List Nat) (pos radius : Nat) :
    (window xs pos radius).length ≤ 2 * radius := by
  rw [window_length]
  omega

theorem unit_at {xs : List Nat} {pos radius i : Nat} (mem : i < (window xs pos radius).length) :
    (window xs pos radius)[i]? = xs[pos - radius + i]? := by
  rw [window_length] at mem
  have bound : i < pos + radius - (pos - radius) := by omega
  simp [window, bound]

theorem paired {hi lo n : Nat} (valid : Escape.scalar hi lo = some n)
    (quoted : Bool) (rest : List Nat) :
    render quoted (hi :: lo :: rest) = point quoted n ++ render quoted rest := by
  rw [render, valid]

theorem single_unquoted (n : Nat) (hi : 0xd800 ≤ n) (lo : n < 0xe000) :
    render false [n] = "\uFFFD" := by
  simp [render, point, hi, lo]

theorem single_quoted (n : Nat) (hi : 0xd800 ≤ n) (lo : n < 0xe000) :
    render true [n] = "\\u" ++ (hex n).toLower := by
  simp [render, point, hi, lo]

/-- A leading surrogate followed by a non-partner does not swallow
    the first unit of the remaining excerpt. -/
theorem unmatched {hi lo : Nat} (lower : 0xd800 ≤ hi) (upper : hi < 0xdc00)
    (bad : lo < 0xdc00 ∨ 0xe000 ≤ lo) (rest : List Nat) :
    render false (hi :: lo :: rest) = "\uFFFD" ++ render false (lo :: rest) := by
  have h : Escape.scalar hi lo = none := by
    unfold Escape.scalar
    split <;> first | rfl | omega
  rw [render, h]
  simp [point, lower, show hi < 0xe000 by omega]

end Vnpm.JsonContext
