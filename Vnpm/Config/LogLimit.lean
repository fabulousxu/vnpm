import Vnpm.Config.Layers
import Vnpm.Config.Numeric

namespace Vnpm.Config

/-- npm tests the unvalidated value twice. NaN satisfies neither > 0
    nor ≤ 0. An object without a primitive representation throws. -/
inductive LogLimit where
  | finite (n : Decimal)
  | unlimited
  | negativeInfinity
  | nan
  | invalid
  deriving BEq, Repr, DecidableEq

namespace LogLimit

def numeric : Value → LogLimit
  | .number n => .finite n
  | .infinity => .unlimited
  | .negativeInfinity => .negativeInfinity
  | _ => .nan

def ofValue (raw : Value) : LogLimit :=
  if raw.noPrimitive then .invalid else
  match raw with
  | .number _ | .infinity | .negativeInfinity => numeric raw
  | .flag b => .finite (if b then 1 else 0)
  | .null | .emptyList => .finite 0
  | _ => ((Numeric.parse? raw.render).map numeric).getD .nan

def read (cfg : Layers) : LogLimit := ofValue ((cfg.get "logs-max").getD (.number 10))

def enabled : LogLimit → Bool
  | .unlimited => true
  | .finite n => decide (n.mantissa > 0)
  | _ => false

def nonpositive : LogLimit → Bool
  | .negativeInfinity => true
  | .finite n => decide (n.mantissa ≤ 0)
  | _ => false

/-- Nominal number of old logs to keep. NaN never authorizes any removal. -/
def retained : LogLimit → Option Nat
  | .finite n =>
    if n.mantissa ≤ 0 then some 0 else
    let whole := Decimal.divide n.mantissa n.exponent
    some (whole.toNat + if Decimal.fromInt whole < n then 1 else 0)
  | .negativeInfinity => some 0
  | _ => none

/-- Compute the nonnegative part of length - logsMax. JS rounds the
    parsed decimal first, then the subtraction, and prints the shortest
    decimal before Array.slice truncates the result. The input guard
    bounds the power even for a value far below the least subnormal. -/
def difference (size : Nat) (d : Decimal) : Option Decimal := do
  if d.exponent == 0 && d.mantissa.natAbs + size < 2 ^ 53 then
    return .fromInt ((Int.ofNat size - d.mantissa).toNat)
  let n := d.mantissa.natAbs
  let base ← if d.exponent > n.log2 + 1075 then some (⟨0,0⟩ : Binary64.Number)
    else Binary64.round n (10 ^ d.exponent)
  let divisor := 2 ^ (-base.power).toNat
  let value := base.significand * 2 ^ base.power.toNat
  let total := size * divisor
  let diff := if d.mantissa < 0 then total + value else total - value
  return (← Binary64.round diff divisor).shortest

/-- The diagnostic uses the untruncated amount. The removal count is
    bounded even for a negative or unbounded limit. -/
def removal (size : Nat) : LogLimit → Option (String × Nat)
  | .invalid | .unlimited => none
  | .nan => some ("NaN",0)
  | .negativeInfinity => some ("Infinity",size)
  | .finite n => do
    let some diff := difference size n |
      if n.mantissa < 0 then some ("Infinity",size) else none
    guard (diff.mantissa > 0)
    return (toString diff, min size (Decimal.divide diff.mantissa diff.exponent).toNat)

end LogLimit

end Vnpm.Config
