import Vnpm.Data.Decimal

/-! Round positive rational magnitudes to binary64 using integer arithmetic.
    JSON lockfiles keep their exact Decimal representation. The configuration
    layer requests the shortest decimal that rounds to the same binary value. -/
namespace Vnpm.Binary64

/-- Nearest integer, choosing the even neighbor at a midpoint. -/
def nearest (n d : Nat) : Nat :=
  let q := n / d
  let r := n % d
  if 2 * r > d ∨ (2 * r = d ∧ q % 2 = 1) then q + 1 else q

/-- A nonnegative finite value is significand * 2 ^ power. The smallest
    spacing, shared by all subnormals and the first normal bin, is 2^-1074. -/
structure Number where
  significand : Nat
  power : Int
  deriving Repr, DecidableEq

def order (n d : Nat) : Int :=
  let top := (n.log2 : Int) - d.log2
  if n * 2 ^ (-top).toNat < d * 2 ^ top.toNat then top - 1 else top

def scaled (n d : Nat) (e : Int) :=
  nearest (n * 2 ^ (-e).toNat) (d * 2 ^ e.toNat)

def normalize (m : Nat) (e : Int) : Option Number :=
  let v : Number := if m = 2 ^ 53 then ⟨2 ^ 52, e + 1⟩ else ⟨m, e⟩
  if v.power > 971 then none else some v

def round (n d : Nat) : Option Number :=
  if n = 0 then some ⟨0, -1074⟩
  else
    let e := max (-1074) (order n d - 52)
    normalize (scaled n d e) e

/-- The exact interval of decimal integers (units of 10^-places) between
    the two rounding midpoints. Odd significands exclude both ties. -/
structure Window where
  center : Nat
  lower : Nat
  upper : Nat
  places : Nat
  deriving Repr

def Number.window (v : Number) : Window :=
  -- Use quarters of one unit in the last place. At an exact power of two
  -- the previous gap is half as wide, except at the subnormal boundary.
  let places := (2 - v.power).toNat
  let unit := 5 ^ places * 2 ^ (v.power - 2).toNat
  let narrow := v.significand = 2 ^ 52 ∧ v.power > -1074
  let exclude := v.significand % 2
  let center := 4 * v.significand * unit
  let left := if narrow then unit else 2 * unit
  ⟨center, center - (left - exclude), center + (2 * unit - exclude), places⟩

/-- Select the closest multiple of 10^p inside the interval. An empty
    interval at this precision calls for one more significant digit. -/
def Window.select (w : Window) (p : Nat) : Option Nat :=
  let step := 10 ^ p
  let lo := (w.lower + step - 1) / step
  let hi := w.upper / step
  if lo ≤ hi then some (max lo (min hi (nearest w.center step))) else none

def Window.choose (w : Window) : Nat → Nat × Nat
  | 0 => (w.center, 0)
  | p + 1 =>
    match w.select (p + 1) with
    | some n => (n, p + 1)
    | none => w.choose p

def atScale (n p places : Nat) : Decimal :=
  ⟨Int.ofNat (n * 10 ^ (p - places)), places - p⟩

def Number.shortest (v : Number) : Decimal :=
  if v.significand = 0 then 0
  else
    let w := v.window
    let (n,p) := w.choose (toString w.upper).length
    atScale n p w.places

/-- The order check precedes exponentiation. Even an extremely large input
    exponent needs no power outside the range determined by the input digits. -/
def decimal (magnitude : Nat) (power : Int) : Option Decimal :=
  if magnitude = 0 then some 0
  else if power = 0 ∧ magnitude < 2 ^ 53 then some (.fromInt magnitude)
  else
    let point := ((toString magnitude).length : Int) + power
    if point > 309 then none
    else if point < -323 then some 0
    else (round (magnitude * 10 ^ power.toNat) (10 ^ (-power).toNat)).map Number.shortest

end Vnpm.Binary64
