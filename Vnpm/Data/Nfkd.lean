import Vnpm.Data.NfkdData

namespace Vnpm.JS.Nfkd

/-- Decompose a Hangul syllable into leading, vowel and optional trailing
    Jamo. The block consists of 19 × 21 × 28 syllables. -/
def syllable (i : Nat) : List Char :=
  let l := Char.ofNat (0x1100 + i / 588)
  let v := Char.ofNat (0x1161 + i / 28 % 21)
  let t := i % 28
  if t == 0 then [l,v] else [l,v,Char.ofNat (0x11a7 + t)]

def translate (table : Array Lower.Interval) (data : Array (List Nat)) (c : Char) : List Char :=
  let n := c.toNat
  if n < 0xa0 then [c]
  else if 0xac00 ≤ n && n ≤ 0xd7a3 then syllable (n - 0xac00)
  else match Lower.find table n with
    | none => [c]
    | some row =>
      let k := row.base + (n - row.first)
      if k < 0x110000 then [Char.ofNat k]
      else match data[k - 0x110000]? with
        | some seq => seq.map Char.ofNat
        | none => [c]

def scalar (c : Char) : List Char := translate codes expansions c

/-- Relative canonical combining order on already decomposed scalars.
    Zero delimits runs. Positive ranks preserve ordering and ties. -/
def rank (c : Char) : Nat :=
  if c.toNat < 0x300 then 0 else ((Lower.find ranks c.toNat).map Lower.Interval.base).getD 0

def before (a b : Char) : Bool := rank a ≤ rank b

def arrange (marks : List Char) := marks.mergeSort before

def flush (out marks : List Char) := (arrange marks.reverse).reverseAux out

/-- Both accumulators are reversed. A run can cross the boundary between
    two decompositions, but never a starter. -/
def go (out marks : List Char) : List Char → List Char
  | [] => (flush out marks).reverse
  | c :: cs =>
    if rank c == 0 then go (c :: flush out marks) [] cs
    else go out (c :: marks) cs

def normalize (s : String) : String :=
  if s.utf8ByteSize == s.length then s
  else String.ofList (go [] [] (s.toList.flatMap scalar))

/-- The key used for string entries in Arborist's case-insensitive map. -/
def mapKey (s : String) := lower (normalize s)

end Vnpm.JS.Nfkd
