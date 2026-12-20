import Vnpm.SemVer.Version
import Init.Data.Order.Ord

namespace Vnpm.SemVer

attribute [local instance] lexOrd

/-- In npm, distinct large decimal identifiers can compare equal after JS
    Number conversion. Round a nonnegative integer to 53 significant bits. -/
def rounded (n : Nat) : Nat :=
  if n ≤ maxSafe then n else
    let unit := 2 ^ (n.log2 - 52)
    let q := n / unit
    let rem := n % unit
    let up := 2 * rem > unit || (2 * rem == unit && q % 2 == 1)
    (if up then q + 1 else q) * unit

abbrev IdRank := Bool × Nat × String

def idRank (s : String) : IdRank :=
  match s.toNat? with
  | some n => (false, rounded n, "")
  | none => (true, 0, s)

def compareIds : List String → List String → Ordering
  | [], [] => .eq
  | [], _ :: _ => .lt
  | _ :: _, [] => .gt
  | a :: as, b :: bs =>
    if a == b then compareIds as bs else compare (idRank a) (idRank b)

def Version.mainRank (v : Version) := (v.major, v.minor, v.patch, v.pre.isEmpty)

def Version.rank (v : Version) := (v.mainRank, v.pre.map idRank)

def Version.regular (v : Version) : Bool :=
  v.pre.all fun s => match s.toNat? with
    | some n => n < maxSafe && toString n == s
    | none => true

/-- Lexicographic comparison suffices for canonical, safe identifiers. For
    huge IDs npm stops at the first spelling difference even if numbers round
    to the same value. This behavior does not define a total preorder. -/
def cmp (a b : Version) : Ordering :=
  if a.regular && b.regular then compare a.rank b.rank
  else match compare a.mainRank b.mainRank with
    | .eq => compareIds a.pre b.pre
    | ord => ord

def cmpBuild (a b : Version) : Ordering :=
  match cmp a b with
  | .eq => compareIds a.build b.build
  | ord => ord

def sign : Ordering → Int
  | .lt => -1
  | .eq => 0
  | .gt => 1

end Vnpm.SemVer
