import Lean.Data.Json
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

/-- nopt accepts leading '+', omitted integer or fractional digits, and
    redundant leading zeroes. Use the same exact decimal storage as JSON. -/
def decimal? (s : String) : Option Lean.JsonNumber := do
  let negative := s.startsWith "-"
  let magnitude := if negative || s.startsWith "+" then (s.drop 1).toString else s
  let whole := (magnitude.takeWhile Char.isDigit).toString
  let rest := (magnitude.drop whole.length).toString
  let integer := (whole.dropWhile (· == '0')).toString
  let integer := if integer.isEmpty then "0" else integer
  let tail ← if rest.startsWith "." then do
      let fraction := (rest.drop 1).toString
      if fraction.toList.head?.any Char.isDigit then pure rest
      else
        guard (!whole.isEmpty)
        pure (".0" ++ fraction)
    else do
      guard (!whole.isEmpty)
      pure rest
  let token := (if negative then "-" else "") ++ integer ++ tail
  let .ok (.num n) := Lean.Json.parse token | none
  return n

def parse? (s : String) : Option Value := do
  if s.isEmpty then return .number 0
  if s == "-Infinity" then return .negativeInfinity
  if s == "Infinity" || s == "+Infinity" then return .infinity
  if let some n := s.toInt? then return .number (.fromInt n)
  if let some n := prefixed s then return .number (.fromInt n)
  return .number (← decimal? s)

end Vnpm.Config.Numeric
