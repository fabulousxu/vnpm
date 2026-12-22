import Vnpm.Registry.NameClass
import Vnpm.Data.Utf16

namespace Vnpm.Registry.NameSegment
open NameClass

inductive Token where
  | literal (c : Char) | one | star | group (g : Bracket)
  deriving BEq, Repr

def Token.ofBracket (b : Bracket) : Token :=
  match b with
  | ⟨false,[.range lo hi]⟩ =>
    if lo == hi && lo < 65536 then .literal (Char.ofNat lo) else .group b
  | _ => .group b

def Token.unicode : Token → Bool
  | .group b => b.items.any Item.unicode
  | _ => false

/-- Extglobs, comments and leading negation are disabled. In particular
    '!' is special only immediately inside a character class. -/
def compile (pattern : String) : List Token := Id.run do
  let cs := pattern.toList.toArray
  let mut cursor := 0
  let mut out : List Token := []
  for c in cs, i in [:cs.size] do
    if i < cursor then continue
    if c == '[' then
      if let some (b,stop) := bracket cs i then
        out := Token.ofBracket b :: out
        cursor := stop
        continue
    if c == '\\' then
      out := .literal (cs[i+1]?.getD '\\') :: out
      cursor := i+2
    else if c == '*' then
      if out.head? != some .star then out := .star :: out
    else if c == '?' then out := .one :: out
    else out := .literal c :: out
  return out.reverse

def units (unicode : Bool) (s : String) :=
  if unicode then s.toList.map Char.toNat else Utf16.units s

def next (input : Array Nat) (states : List Nat) (test : Nat → Bool) : List Nat :=
  states.filterMap fun i => if input[i]?.any test then some (i+1) else none

/-- Positions are sorted. A star reaches every position after the first
    live one, with no recursive exploration of alternative splits. -/
def step (unicode : Bool) (input : Array Nat) (states : List Nat) : Token → List Nat
  | .literal c =>
    (units unicode (String.singleton c)).foldl (fun ps unit => next input ps (· == unit)) states
  | .star =>
    match states with
    | [] => []
    | i :: _ => List.range' i (input.size + 1 - i)
  | .one => next input states (fun _ => true)
  | .group b => next input states b.accepts

def matchesTokens (tokens : List Token) (name : String) : Bool :=
  let unicode := tokens.any Token.unicode
  let input := (units unicode name).toArray
  (tokens.foldl (step unicode input) [0]).contains input.size

def accepts (pattern name : String) : Bool :=
  if !pattern.toList.any (fun c => "*?[\\".contains c) then pattern == name
  else
    let tokens := compile pattern
    if name == "." || name == ".." then tokens == name.toList.map Token.literal
    else if name.startsWith "." && tokens.head? != some (.literal '.') then false
    else matchesTokens tokens name

end Vnpm.Registry.NameSegment
