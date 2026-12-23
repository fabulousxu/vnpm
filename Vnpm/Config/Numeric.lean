import Vnpm.Data.Json
import Vnpm.Data.Space
import Vnpm.Data.Binary64
import Vnpm.Config.Schema

namespace Vnpm.Config.Numeric

def digit? (c : Char) : Option Nat :=
  if c.isDigit then some (c.toNat - '0'.toNat)
  else if 'a' ≤ c.toLower && c.toLower ≤ 'f' then some (10 + c.toLower.toNat - 'a'.toNat)
  else none

def append (radix acc : Nat) (c : Char) : Option Nat := do
  let d ← digit? c
  guard (d < radix)
  return acc * radix + d

/-- Non-decimal ECMAScript literals have no sign. A prefix alone is invalid. -/
def prefixed (s : String) : Option Nat := do
  let radix ← match (s.take 2).toString.toLower with
    | "0x" => some 16
    | "0b" => some 2
    | "0o" => some 8
    | _ => none
  let digits := (s.drop 2).toString
  guard (!digits.isEmpty)
  digits.toList.foldlM (append radix) 0

/-- Limit the exponent relative to the number of supplied digits, but still
    consume every digit. A malformed suffix must not become an infinity. -/
def exponent? (input : String) (bound : Nat) : Option Int := do
  let negative := input.startsWith "-"
  let text := if negative || input.startsWith "+" then (input.drop 1).toString else input
  guard (!text.isEmpty)
  let value ← text.toList.foldlM (fun n c => do
    let next ← append 10 n c
    pure (min bound next)) 0
  return if negative then -(value : Int) else value

def convert (negative : Bool) (magnitude : Nat) (power : Int) : Value :=
  match Binary64.decimal magnitude power with
  | none => if negative then .negativeInfinity else .infinity
  | some n => .number (if negative then -n else n)

/-- nopt accepts an optional sign, omitted integer or fractional digits,
    and redundant leading zeroes. Keep the exponent separate until rounding. -/
def decimal? (s : String) : Option Value := do
  let negative := s.startsWith "-"
  let unsigned := if negative || s.startsWith "+" then (s.drop 1).toString else s
  let body := (unsigned.takeWhile fun c => c != 'E' && c != 'e').toString
  let power ← if body.length == unsigned.length then pure 0
    else exponent? (unsigned.drop (body.length + 1)).toString (body.length + 400)
  let (whole, fraction) ← match body.splitOn "." with
    | [whole] => some (whole, "")
    | [whole, fraction] => some (whole, fraction)
    | _ => none
  let magnitude ← (whole ++ fraction).toNat?
  return convert negative magnitude (power - fraction.length)

def parse? (s : String) : Option Value := do
  let s := JS.trim s
  if s.isEmpty then return .number 0
  if s == "-Infinity" then return .negativeInfinity
  if s == "Infinity" || s == "+Infinity" then return .infinity
  if let some n := s.toInt? then return convert (n < 0) n.natAbs 0
  if let some n := prefixed s then return convert false n 0
  decimal? s

end Vnpm.Config.Numeric
