import Vnpm.SemVer.Order

namespace Vnpm.SemVer

inductive Relation where
  | eq | gt | ge | lt | le
  deriving Repr, DecidableEq, Inhabited

def Relation.symbol : Relation → String
  | .eq => ""
  | .gt => ">"
  | .ge => ">="
  | .lt => "<"
  | .le => "<="

structure Comparator where
  op : Relation
  target : Version
  deriving Repr, DecidableEq, Inhabited

def Comparator.format (c : Comparator) : String := c.op.symbol ++ c.target.format

def Comparator.test (c : Comparator) (v : Version) : Bool :=
  let order := cmp v c.target
  match c.op with
  | .eq => order == .eq
  | .gt => order == .gt
  | .ge => order.isGE
  | .lt => order == .lt
  | .le => order.isLE

def Comparator.admitsPre (c : Comparator) (v : Version) : Bool :=
  !c.target.pre.isEmpty && c.target.major == v.major &&
    c.target.minor == v.minor && c.target.patch == v.patch

/-- Each alternative is a conjunction. An empty conjunction is the wildcard.
    The prerelease exception must occur within the successful alternative. -/
structure Range where
  alternatives : List (List Comparator)
  loose : Bool := false
  includePre : Bool := false
  deriving Repr, DecidableEq, Inhabited

namespace Range

def format (range : Range) : String :=
  String.intercalate "||" (range.alternatives.map fun cs =>
    String.intercalate " " (cs.map Comparator.format))

def matchesAll (cs : List Comparator) (v : Version) (includePre : Bool) : Bool :=
  cs.all (·.test v) && (v.pre.isEmpty || includePre || cs.any (·.admitsPre v))

def test (range : Range) (v : Version) : Bool :=
  range.alternatives.any (matchesAll · v range.includePre)

def satisfies (range : Range) (raw : String) : Bool :=
  (SemVer.parse raw range.loose).any range.test

structure Candidate where
  text : String
  version : Version
  deriving DecidableEq, Repr

def candidates (range : Range) (versions : List String) : List Candidate :=
  versions.filterMap fun text => do
    let v ← SemVer.parse text range.loose
    guard (range.test v)
    return ⟨text, v⟩

/-- Keep the first spelling on a tie. A left-to-right scan also preserves
    the upstream behavior for prerelease IDs with numeric precision loss. -/
def pick (highest : Bool) (a b : Candidate) : Candidate :=
  if cmp a.version b.version == (if highest then .lt else .gt) then b else a

def scan (highest : Bool) (leader : Candidate) : List Candidate → Candidate
  | [] => leader
  | x :: xs => scan highest (pick highest leader x) xs

def select (range : Range) (versions : List String) (highest := true) : Option String :=
  match range.candidates versions with
  | [] => none
  | x :: xs => some (scan highest x xs).text

end Range

end Vnpm.SemVer
