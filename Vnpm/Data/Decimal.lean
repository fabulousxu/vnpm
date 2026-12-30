import Std.Internal.Parsec

namespace Vnpm

/-- A finite decimal with value mantissa / 10^exponent. Keep the decimal
    precision of lockfiles and never expand a negative exponent just to print it. -/
structure Decimal where
  mantissa : Int
  exponent : Nat
  deriving DecidableEq, Hashable, Inhabited, Repr

namespace Decimal

def fromInt (n : Int) : Decimal := ⟨n, 0⟩

instance : Coe Int Decimal := ⟨fromInt⟩
instance : Coe Nat Decimal := ⟨fun n => fromInt n⟩
instance : OfNat Decimal n := ⟨fromInt n⟩
instance : Neg Decimal := ⟨fun n => ⟨-n.mantissa, n.exponent⟩⟩

private def zeros (n : Nat) : String := String.ofList (List.replicate n '0')

/-- Decide x < y × 10^k without materializing a power larger than the
    bit width needed to distinguish x from the scaled nonzero integer. -/
def belowScaled (x y : Int) (k : Nat) : Bool :=
  if y == 0 then decide (x < 0)
  else if x.natAbs.log2 < k then decide (0 < y)
  else decide (x < y * 10 ^ k)

def lt (x y : Decimal) : Bool :=
  if y.exponent ≤ x.exponent then
    belowScaled x.mantissa y.mantissa (x.exponent - y.exponent)
  else
    belowScaled (-y.mantissa) (-x.mantissa) (y.exponent - x.exponent)

/-- Floor division for millisecond offsets, with the same bound on the power. -/
def divide (x : Int) (k : Nat) : Int :=
  if x.natAbs.log2 < k then (if x < 0 then -1 else 0)
  else x / 10 ^ k

instance : LT Decimal := ⟨fun x y => x.lt y = true⟩
instance (x y : Decimal) : Decidable (x < y) := inferInstanceAs (Decidable (x.lt y = true))

/-- Match ECMAScript's choice between plain and scientific notation for
    the exact decimal digits. This does not round through Float64. -/
def render (d : Decimal) : String := Id.run do
  if d.mantissa == 0 then return "0"
  let negative := if d.mantissa < 0 then "-" else ""
  let raw := toString d.mantissa.natAbs
  let point := (raw.length : Int) - d.exponent
  let digits := (raw.dropEndWhile (· == '0')).toString
  if point ≤ -6 || point > 21 then
    let tail := if digits.length == 1 then "" else "." ++ (digits.drop 1).toString
    let sign := if point > 0 then "+" else ""
    return negative ++ (digits.take 1).toString ++ tail ++ "e" ++ sign ++ toString (point - 1)
  if point ≤ 0 then return negative ++ "0." ++ zeros point.natAbs ++ digits
  let k := point.toNat
  if k ≥ digits.length then return negative ++ digits ++ zeros (k - digits.length)
  return negative ++ (digits.take k).toString ++ "." ++ (digits.drop k).toString

instance : ToString Decimal := ⟨render⟩

/-- Positive powers require a larger integer. Keep the input limit imposed
    by the original scalar parser. A negative power only changes the scale. -/
def shift (n : Decimal) (negative : Bool) (power : Nat) : Option Decimal :=
  if negative then some ⟨n.mantissa, n.exponent + power⟩
  else if power > 100000 then none
  else some ⟨n.mantissa * (10 : Int) ^ (power - n.exponent), n.exponent - power⟩

open Std.Internal.Parsec Std.Internal.Parsec.String

/-- Parse the same sign, digits and fraction for exact decimals and
    JavaScript numbers. Leave the exponent unapplied until the caller
    selects a representation. -/
def parts (readPower : Decimal → Parser Nat) : Parser (Decimal × Bool × Nat) := do
  let negative := (← peek!) == '-'
  if negative then skip
  let integer ← if (← peek!) == '0' then skip *> pure 0 else digits
  let mut value : Decimal := fromInt integer
  if (← peek?) == some '.' then
    skip
    let fraction ← many1Chars digit
    let some tail := fraction.toNat? | fail "fraction expected"
    value := ⟨Int.ofNat (integer * 10 ^ fraction.length + tail), fraction.length⟩
  if negative then value := -value
  let marker ← peek?
  if marker != some 'e' && marker != some 'E' then return (value, false, 0)
  skip
  let sign ← peek!
  if sign == '+' || sign == '-' then skip
  return (value, sign == '-', ← readPower value)

def number : Parser Decimal := do
  let (value, negative, power) ← parts (fun _ => digits)
  if power == 0 then return value
  let some result := shift value negative power | fail "exponent too large"
  return result

end Decimal

end Vnpm
