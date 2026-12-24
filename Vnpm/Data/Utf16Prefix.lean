import Vnpm.Data.Utf16

namespace Vnpm.Utf16

/-- Scan whole scalar values, replacing the final half pair only for display. -/
def takeAux : List Char → Nat → String → String
  | [], _, acc => acc
  | _ :: _, 0, acc => acc
  | c :: cs, n + 1, acc =>
    if c.toNat < 0x10000 then takeAux cs n (acc.push c)
    else if n = 0 then acc.push '\ufffd'
    else takeAux cs (n - 1) (acc.push c)

def takeUnits (s : String) (limit : Nat) : String := takeAux s.toList limit ""

def trailingHigh? (input : List Nat) : Option Nat :=
  input.getLast?.filter fun n => 0xd800 ≤ n && n < 0xdc00

end Vnpm.Utf16
