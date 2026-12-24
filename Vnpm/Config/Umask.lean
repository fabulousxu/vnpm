import Vnpm.Config.Numeric

namespace Vnpm.Config.Umask

inductive Token where
  | octal (digits : List Char)
  | decimal (digits : List Char)
  deriving Inhabited, BEq, Repr

def octalDigit (c : Char) : Bool := '0' ≤ c && c ≤ '7'

def octal (digits : List Char) : Option Token :=
  if !digits.isEmpty && digits.all octalDigit then some (.octal digits) else none

/-- A leading zero belongs to the radix marker. It may not be used
    as the first digit of a decimal fallback after octal parsing fails. -/
def classify : List Char → Option Token
  | [] => none
  | '0' :: 'o' :: rest => octal rest
  | '0' :: rest => octal rest
  | c :: rest => if c.isDigit && rest.all Char.isDigit then some (.decimal (c :: rest)) else none

def number : Token → Nat
  | .octal cs => cs.foldl (fun n c => n * 8 + (c.toNat - 48)) 0
  | .decimal cs => cs.foldl (fun n c => n * 10 + (c.toNat - 48)) 0

def parse (s : String) : Option Nat := (classify s.toList).map number

/-- Text is parsed as an exact integer, then crosses the same Number
    boundary as parseInt. Keep a failed spelling for nopt's diagnostic. -/
def read (s : String) : Value :=
  match parse s with
  | none => .text s
  | some n => Numeric.convert false n 0

/-- Text is checked for syntax, while an already numeric field is
    checked against the permission bits when nopt cleans a layer. -/
def inRange (n : Nat) : Bool := n ≤ 511

end Vnpm.Config.Umask
