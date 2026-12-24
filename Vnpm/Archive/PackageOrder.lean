import Vnpm.Data.Json

namespace Vnpm.Archive.PackageOrder

inductive Mode where
  | archive | report | workspace
  deriving Repr, BEq, DecidableEq

/-- The fast collation table covers printable ASCII. A long numeric run
    also needs ICU in listing mode because its numeric segments are bounded. -/
def needed (mode : Mode) (path : String) : Bool :=
  path.toList.any (fun c => c.toNat < 32 || c.toNat > 126) ||
    (mode == .report && path.utf8ByteSize > 254)

/-- Only string components are passed to the locale service. It never
    receives a package manifest, a file handle or archive payload. -/
def components (mode : Mode) (name : String) : List String :=
  match mode with
  | .archive =>
    let base := (name.splitOn "/").getLast?.getD ""
    let ext := if (base.drop 1).contains '.' then "." ++ ((base.splitOn ".").getLast?.getD "") else ""
    [ext,base,if name.startsWith "@" then "./" ++ name else name]
  | .report | .workspace => [name]

structure Rank where
  group : Nat
  base : Nat
  path : Nat
  deriving Repr, BEq

def decode (mode : Mode) (n : Nat) : List Nat → Option Rank
  | [a,b,c] =>
    let valid := match mode with
      | .archive => decide (a < n) && b < n
      | .report => decide (a < 2) && b == 0
      | .workspace => a == 0 && b == 0
    if valid && c < n then some ⟨a,b,c⟩ else none
  | _ => none

def before (a b : Rank) : Bool :=
  if a.group != b.group then a.group < b.group
  else if a.base != b.base then a.base < b.base
  else a.path ≤ b.path

def sorted {α : Type} (pairs : List (Rank × α)) : List (Rank × α) :=
  pairs.mergeSort (fun a b => before a.1 b.1)

/-- Locale equality is allowed (for instance composed and decomposed
    accents). Preserve the input order within each equal rank. -/
def reorder {α : Type} (items : List α) (ranks : List Rank) : Option (List α) :=
  if ranks.length == items.length then
    some ((sorted (ranks.zip items)).map Prod.snd)
  else none

def applyRanks {α : Type} (mode : Mode) (items : List α) (rows : List (List Nat)) :
    Option (List α) := do
  let ranks ← rows.mapM (decode mode items.length)
  reorder items ranks

/-- Rank indices are nonnegative integers. Reject invalid slots rather
    than dropping them or projecting non-arrays to empty rows. -/
def index? : Json → Option Nat
  | .num ⟨.ofNat n, 0⟩ => some n
  | _ => none

def indices? : Json → Option (List Nat)
  | .arr xs => xs.mapM index?
  | _ => none

def applyReply {α : Type} (mode : Mode) (items : List α) : Json → Option (List α)
  | .arr xs => xs.mapM indices? >>= applyRanks mode items
  | _ => none

end Vnpm.Archive.PackageOrder
