import Vnpm.Data.LowerData

namespace Vnpm.JS.Lower

/-- Search a half-open subrange of a sorted interval table. -/
def search (rows : Array Interval) (n lo hi : Nat) : Option Interval :=
  if lo < hi then
    let m := (lo + hi) / 2
    match rows[m]? with
    | none => none
    | some row =>
      if n < row.first then search rows n lo m
      else if row.last < n then search rows n (m+1) hi
      else some row
  else none
termination_by hi - lo
decreasing_by all_goals omega

def find (rows : Array Interval) (n : Nat) : Option Interval :=
  search rows n 0 rows.size

def simple (c : Char) : Char :=
  if c.toNat < 128 then c.toLower
  else match find mapping c.toNat with
    | none => c
    | some row => Char.ofNat (row.base + (c.toNat - row.first))

/-- Ignorables are transparent when looking for a cased neighbor.
    This includes characters that have both properties. -/
inductive Context where
  | cased | skip | other
  deriving DecidableEq, Repr

def classify (c : Char) : Context :=
  match (find context c.toNat).map Interval.base with
  | some 1 => .cased
  | some 2 => .skip
  | _ => .other

def next (previous : Bool) (c : Char) : Bool :=
  match classify c with
  | .cased => true
  | .skip => previous
  | .other => false

def following : List Char → Bool
  | [] => false
  | c :: cs =>
    match classify c with
    | .cased => true
    | .skip => following cs
    | .other => false

/-- Default (locale-independent) lowercasing has one expansion and
    one contextual rule. Only a capital sigma needs lookahead. -/
def one (previous : Bool) (c : Char) (rest : List Char) : List Char :=
  if c == 'İ' then ['i',Char.ofNat 0x0307]
  else if c == 'Σ' && previous && !following rest then ['ς']
  else [simple c]

def loop (previous : Bool) (out : List Char) : List Char → List Char
  | [] => out.reverse
  | c :: cs => loop (next previous c) ((one previous c cs).reverseAux out) cs

end Vnpm.JS.Lower

namespace Vnpm.JS

/-- ECMAScript String.prototype.toLowerCase, without locale tailoring. -/
def lower (s : String) : String :=
  if s.utf8ByteSize == s.length then s.toLower
  else String.ofList (Lower.loop false [] s.toList)

end Vnpm.JS
