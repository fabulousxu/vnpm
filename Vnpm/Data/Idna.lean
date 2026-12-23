import Vnpm.Data.Binary
import Vnpm.Data.IdnaData
import Vnpm.Data.Punycode

namespace Vnpm.Idna

namespace Data

/-- Each four Base64 characters encode exactly one 24-bit integer.
    Read only the cells visited during a lookup. -/
def cell (data : ByteArray) (i : Nat) : Nat :=
  let digit := fun j => (Binary.sextet (Char.ofNat (data[4*i+j]?.getD 0).toNat)).getD 0
  digit 0 * 262144 + digit 1 * 4096 + digit 2 * 64 + digit 3

/-- First index whose key is greater than the target in [lo,hi). -/
def upper (key : Nat → Nat) (target lo hi : Nat) : Nat :=
  if lo < hi then
    let mid := (lo+hi)/2
    if target < key mid then upper key target lo mid
    else upper key target (mid+1) hi
  else lo
termination_by hi-lo
decreasing_by all_goals omega

def bandData := bands.toUTF8
def pairData := pairs.toUTF8
def expansionData := expansions.toUTF8

/-- Bands store first code point, packed properties, mapping
    index and decomposition index.
    Index zero is identity, one is disallowed, two is ignored. Other
    indices point to a length followed by Unicode scalars. -/
def band (n : Nat) : Nat :=
  4 * (upper (fun i => cell bandData (4*i)) n 0 (bandData.size/16) - 1)

def mapping (n : Nat) (decompose := false) : Option (List Nat) := do
  let action := cell bandData (band n + if decompose then 3 else 2)
  if action == 0 then return [n]
  if action == 1 then return ← none
  if action == 2 then return []
  return (List.range (cell expansionData action)).map fun j =>
    cell expansionData (action+1+j)

def pairKey (a b : Nat) := a * 0x110000 + b

def pair (a b : Nat) : Option Nat := do
  let key := fun i => pairKey (cell pairData (3*i)) (cell pairData (3*i+1))
  let target := pairKey a b
  let i := upper key target 0 (pairData.size/12) - 1
  guard (key i = target)
  return cell pairData (3*i+2)

end Data

structure Scalar where
  code : Nat
  rank : Nat
  mark : Bool
  direction : Nat
  joining : Nat
  deriving Repr, BEq

def scalar (n : Nat) : Scalar :=
  let f := Data.cell Data.bandData (Data.band n + 1)
  ⟨n, f%256, f/256%2 == 1, f/512%8, f/4096⟩

/-- Hangul syllables use algorithmic composition. Precomposed syllables
    are already starters and do not need table entries. -/
def combine (a b : Nat) : Option Nat :=
  if 0x1100 ≤ a ∧ a < 0x1113 ∧ 0x1161 ≤ b ∧ b < 0x1176 then
    some (0xAC00 + ((a-0x1100)*21 + (b-0x1161))*28)
  else if 0xAC00 ≤ a ∧ a < 0xD7A4 ∧ (a-0xAC00)%28 = 0 ∧ 0x11A7 < b ∧ b < 0x11C3 then
    some (a + (b-0x11A7))
  else Data.pair a b

def sortMarks (marks : List Scalar) : Array Scalar :=
  (marks.reverse.mergeSort (fun a b => a.rank ≤ b.rank)).toArray

/-- Canonical ordering is stable and never crosses a starter. -/
def reorder (points : List Nat) : Array Scalar := Id.run do
  let mut out := #[]
  let mut pending := []
  for n in points do
    let s := scalar n
    if s.rank == 0 then
      out := (out ++ sortMarks pending).push s
      pending := []
    else pending := s :: pending
  return out ++ sortMarks pending

/-- A previous uncombined mark of equal or higher class blocks composition. -/
def compose (points : Array Scalar) : Array Scalar := Id.run do
  let mut out : Array Scalar := #[]
  let mut starter := 0
  let mut last := 0
  for s in points do
    if last == 0 || last < s.rank then
      if let some prev := out[starter]? then
        if prev.rank == 0 then
          if let some combined := combine prev.code s.code then
            out := out.set! starter (scalar combined)
            continue
    if s.rank == 0 then starter := out.size
    last := s.rank
    out := out.push s
  return out

/-- The pinned Node version uses a distinct Hangul condition when
    deciding whether to normalize. A final Jamo after a syllable with
    a trailing consonant triggers a pass. During the pass only an LV
    syllable can actually take a following consonant (see combine). -/
def triggers (a b : Nat) : Bool :=
  if 0xAC00 ≤ a ∧ a < 0xD7A4 then
    (a-0xAC00)%28 != 0 && 0x11A7 < b && b < 0x11C3
  else (combine a b).isSome

/-- The pinned URL reader runs normalization on the whole mapped
    hostname when combining marks are out of order or a starter has
    a potential composition. -/
def needsComposition (points : List Scalar) : Bool := Id.run do
  let mut starter := none
  let mut last := 0
  for s in points do
    if s.rank != 0 && s.rank < last then return true
    if last == 0 || last < s.rank then
      if let some a := starter then
        if triggers a s.code then return true
    if s.rank == 0 then starter := some s.code
    last := s.rank
  return false

def normalize (text : String) : Option (List Scalar) := do
  let parts ← text.toList.mapM (fun c => Data.mapping c.toNat)
  let mapped := parts.flatten.map scalar
  if !needsComposition mapped then return mapped
  let decomposed ← mapped.mapM (fun s => Data.mapping s.code true)
  return (compose (reorder decomposed.flatten)).toList

/-- A right-to-left label starts with R/AL, cannot mix European and
    Arabic numbers, and ends with a letter or number before trailing
    non-spacing marks. The numeric tags follow check_url_data.py. -/
def directionOK (points : List Scalar) : Bool := Id.run do
  let classes := points.map (·.direction)
  if !(classes.contains 1 || classes.contains 2) then return true
  if classes.head? != some 1 || classes.contains 0 then return false
  if classes.contains 2 && classes.contains 3 then return false
  return (classes.reverse.find? (· != 6)).any fun tag => [1,2,3,5].contains tag

def joinsRight (points : List Scalar) : Bool :=
  points.any fun s => s.joining == 2 || s.joining == 3

/-- The first join control determines this branch of the pinned
    reader. A virama may precede either control. A non-joiner can also
    have joining characters on both sides. Labels without controls use
    the direction checks above. -/
def context (virama left : Bool) : List Scalar → Option Bool
  | [] => none
  | s :: tail =>
    if s.code == 0x200d then some virama
    else if s.code == 0x200c then some (virama || (left && joinsRight tail))
    else context (s.rank == Data.virama) (left || s.joining == 1 || s.joining == 3) tail

def label (points : List Scalar) : Option String := do
  guard (!points.head?.any (·.mark))
  let text := String.ofList (points.map fun c => Char.ofNat c.code)
  if points.all (·.code < 128) then return text
  guard (!text.startsWith "xn--" && (context false false points).getD (directionOK points))
  return "xn--" ++ Punycode.encode text

def ascii (text : String) : Option String := do
  if text.utf8ByteSize == text.length then return text.toLower
  let labels := (← normalize text).splitOnP (·.code == 46)
  return String.intercalate "." (← labels.mapM label)

end Vnpm.Idna
