import Vnpm.Registry.CharacterData
import Vnpm.Data.Base64

namespace Vnpm.Registry.NameClass

/-- Categories of interest are mutually exclusive. See check_chars.py
    for precedence, including letter numbers and connector punctuation. -/
def bands := (Binary.decode64 encoded).getD ByteArray.empty

def band (i : Nat) : Nat :=
  let byte := fun j : Nat => (bands[j]?.getD 0).toNat
  byte (3*i) * 65536 + byte (3*i+1) * 256 + byte (3*i+2)

def find (n lo hi : Nat) : Nat → Nat
  | 0 => lo
  | fuel+1 =>
    if hi ≤ lo + 1 then lo
    else
      let mid := (lo + hi) / 2
      if band mid / 11 ≤ n then find n mid hi fuel
      else find n lo mid fuel

def category (n : Nat) := band (find n 0 (bands.size / 3) (bands.size / 3)) % 11

def classes := ["alnum","alpha","ascii","blank","cntrl","digit","graph","lower","print",
  "punct","space","upper","word","xdigit"]

def property (n : Nat) (name : String) : Bool :=
  let k := category n
  match name with
  | "alnum" => 1 ≤ k && k ≤ 4
  | "alpha" => 1 ≤ k && k ≤ 3
  | "ascii" => n ≤ 127
  | "blank" => k == 7 || n == 9
  | "cntrl" => k == 9
  | "digit" => k == 4
  | "graph" => k < 7
  | "lower" => k == 1
  -- The pinned minimatch maps this particular group to Unicode C.
  | "print" => k == 9 || k == 10
  | "punct" => k == 5 || k == 6
  | "space" => k == 7 || k == 8 || (9 ≤ n && n ≤ 13)
  | "upper" => k == 2
  | "word" => 1 ≤ k && k ≤ 5
  | "xdigit" => (48 ≤ n && n ≤ 57) || (65 ≤ n && n ≤ 70) || (97 ≤ n && n ≤ 102)
  | _ => false

inductive Item where
  | range (lo hi : Nat)
  | named (name : String)
  deriving BEq, Repr

def Item.accepts (n : Nat) : Item → Bool
  | .range lo hi => lo ≤ n && n ≤ hi
  | .named name => property n name

def Item.unicode : Item → Bool
  | .named name => name != "ascii" && name != "xdigit"
  | _ => false

structure Bracket where
  negative : Bool
  items : List Item
  deriving BEq, Repr

/-- "graph" has its own complemented character set in minimatch. An
    invalid or empty range can never become a match-all when negated. -/
def Bracket.accepts (b : Bracket) (n : Nat) : Bool :=
  let regular := b.items.filter (· != .named "graph")
  (!regular.isEmpty && regular.any (Item.accepts n) != b.negative) ||
    (b.items.contains (.named "graph") && property n "graph" != b.negative)

private def posix (cs : Array Char) (i : Nat) : Option String := do
  guard (cs[i]? == some '[' && cs[i+1]? == some ':')
  let name ← classes.find? fun k =>
    String.ofList (cs.extract (i+2) (i+4+k.length)).toList == k ++ ":]"
  return name

private def charAt (cs : Array Char) (i : Nat) : Char × Nat :=
  if cs[i]? == some '\\' && i+1 < cs.size then (cs[i+1]?.getD '\\',i+2)
  else (cs[i]?.getD '\\',i+1)

/-- The first ']' after the optional negation is a literal. No closing
    bracket means that the opening '[' must also be taken literally. -/
def bracket (cs : Array Char) (start : Nat) : Option (Bracket × Nat) := Id.run do
  let neg := cs[start+1]? == some '!' || cs[start+1]? == some '^'
  let first := start + if neg then 2 else 1
  let mut cursor := first
  let mut items := []
  for i in [first:cs.size] do
    if i < cursor then continue
    if i > first && cs[i]? == some ']' then return some (⟨neg,items⟩, i+1)
    if let some name := posix cs i then
      items := Item.named name :: items
      cursor := i + name.length + 4
      continue
    let (lo,next) := charAt cs i
    if cs[next]? == some '-' && next+1 < cs.size && cs[next+1]? != some ']' then
      if (posix cs (next+1)).isSome then return some (⟨false,[]⟩,cs.size)
      let (hi,stop) := charAt cs (next+1)
      if lo ≤ hi then items := .range lo.toNat hi.toNat :: items
      cursor := stop
    else
      items := .range lo.toNat lo.toNat :: items
      cursor := next
  return none

end Vnpm.Registry.NameClass
