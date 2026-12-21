import Std.Internal.Parsec

namespace Vnpm.Escape

open Std.Internal.Parsec Std.Internal.Parsec.String

def unit : Parser Nat := do
  let mut n := 0
  for _ in [:4] do
    let c ← hexDigit
    n := n * 16 + (if c.isDigit then c.toNat - 48 else c.toLower.toNat - 87)
  return n

/-- JSON's UTF-16 pair in high, low order. Reject invalid or reversed
    pairs before mapping them to a scalar value. -/
def scalar (hi lo : Nat) : Option Nat :=
  if 0xd800 ≤ hi ∧ hi < 0xdc00 ∧ 0xdc00 ≤ lo ∧ lo < 0xe000 then
    some (0x10000 + (hi - 0xd800) * 1024 + (lo - 0xdc00))
  else none

def second (hi : Nat) : Parser Char := do
  skipString "\\u"
  let some code := scalar hi (← unit) | fail "expected trailing surrogate"
  return Char.ofNat code

/-- Lean strings store Unicode scalars. Consume a second escape only if
    it is a valid trailing surrogate, and replace unpaired units with U+FFFD. -/
def unicode : Parser Char := do
  let n ← unit
  if n < 0xd800 || n ≥ 0xe000 then return Char.ofNat n
  if n ≥ 0xdc00 then return '\uFFFD'
  attempt (second n) <|> pure '\uFFFD'

def escaped : Parser Char := do
  match ← any with
  | 'n' => return '\n'
  | 'r' => return '\r'
  | 't' => return '\t'
  | 'b' => return '\x08'
  | 'f' => return '\x0c'
  | 'u' => unicode
  | c =>
    if c == '"' || c == '\\' || c == '/' then return c
    fail "invalid escape"

def character : Parser Char := do
  let c ← peek!
  if c == '"' || c.toNat < 32 then fail "expected string character"
  skip
  if c == '\\' then escaped else return c

def quoted : Parser String := skipChar '"' *> manyChars character <* skipChar '"'

end Vnpm.Escape
