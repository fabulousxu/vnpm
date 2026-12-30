import Vnpm.Data.Json
import Vnpm.Data.Binary64

namespace Vnpm.ManifestJson

/-- A larger exponent cannot affect the serialized value. Account for
    long fractional parts and coefficients before clamping either sign. -/
def bound (value : Decimal) :=
  value.exponent + (toString value.mantissa.natAbs).length + 324

def append (limit n : Nat) (c : Char) : Nat :=
  min limit (10 * n + (c.toNat - '0'.toNat))

def exponent (value : Decimal) (text : String) : Nat :=
  text.toList.foldl (append (bound value)) 0

/-- JSON.parse followed by JSON.stringify on manifest numbers. Negative
    zero serializes as 0 and infinities serialize as null. The exact
    decimal parser remains available for lockfiles and internal records. -/
def project (value : Decimal) (negative : Bool) (power : Nat) : Json :=
  let scale := (if negative then -(power : Int) else power) - value.exponent
  match Binary64.decimal value.mantissa.natAbs scale with
  | some n => .num (if value.mantissa < 0 then -n else n)
  | none => .null

open Std.Internal.Parsec Std.Internal.Parsec.String

def number : Parser Json := do
  let (value, negative, power) ← Decimal.parts fun d => exponent d <$> many1Chars digit
  return project value negative power

def parse (text : String) : Except String Json := Json.parseWith number text

def parseFile (text : String) : Except String Json :=
  parse (text.dropPrefix "\uFEFF").toString

end Vnpm.ManifestJson
