import Vnpm.SemVer.Version

namespace Vnpm.Diff

/-- Keep line terminators in the tokens. A final unterminated line is a
    separate token, and a trailing LF does not introduce an empty line. -/
def tokens (pieces : List String) : List String :=
  let last := pieces.getLast?.getD ""
  (pieces.dropLast.map (· ++ "\n")) ++ if last.isEmpty then [] else [last]

def lines (s : String) : List String :=
  tokens ((s.split '\n').toList.map String.Slice.copy)

def equals (ignoreSpace : Bool) (a b : String) : Bool :=
  if ignoreSpace then SemVer.trim a == SemVer.trim b else a == b

inductive Edit
  | keep (before after : String)
  | drop (before : String)
  | add (after : String)
  deriving BEq, Repr, Inhabited

def Edit.old : Edit → Option String
  | .keep a _ | .drop a => some a
  | .add _ => none

def Edit.next : Edit → Option String
  | .keep _ b | .add b => some b
  | .drop _ => none

def Edit.valid (ignoreSpace : Bool) : Edit → Bool
  | .keep a b => equals ignoreSpace a b
  | _ => true

def checks (before after : List String) (ignoreSpace : Bool) (edits : List Edit) : Bool :=
  edits.filterMap Edit.old == before && edits.filterMap Edit.next == after &&
    edits.all (Edit.valid ignoreSpace)

structure Path where
  x : Nat := 0
  y : Nat := 0
  rev : List Edit := []

def Path.extend (path : Path) (a b : Array String) (ignoreSpace : Bool) : Path := Id.run do
  let mut p := path
  for _ in [:min (a.size - p.x) (b.size - p.y)] do
    let left := a[p.x]!
    let right := b[p.y]!
    if !equals ignoreSpace left right then break
    p := ⟨p.x + 1, p.y + 1, .keep left right :: p.rev⟩
  return p

abbrev Frontier := Std.HashMap Int Path

/-- On a tie in the number of consumed old lines, use the path ending in
    insertion. The comparison is made *before* extending the new diagonal. -/
def candidate (f : Frontier) (k : Int) (p : Path) (inserted : Bool) : Frontier :=
  match f[k]? with
  | none => f.insert k p
  | some prev =>
    if prev.x < p.x || (prev.x == p.x && inserted) then f.insert k p else f

def advance (f : Frontier) (a b : Array String) : Frontier := Id.run do
  let mut next : Frontier := {}
  for (k, p) in f do
    if let some line := a[p.x]? then
      next := candidate next (k+1) ⟨p.x+1, p.y, .drop line :: p.rev⟩ false
    if let some line := b[p.y]? then
      next := candidate next (k-1) ⟨p.x, p.y+1, .add line :: p.rev⟩ true
  return next

/-- Myers frontier search, indexed by x - y. Each round adds one edit.
    Exhaustion is an explicit failure and never yields a partial patch. -/
def search (a b : Array String) (ignoreSpace : Bool) (budget : Nat) :
    Except String (List Edit) := do
  let mut f : Frontier := (∅ : Frontier).insert 0 {}
  let mut work := budget
  for _ in [:a.size + b.size + 1] do
    if f.size > work then throw "diff edit budget exhausted"
    work := work - f.size
    let mut extended : Frontier := {}
    for (k, path) in f do
      let p := path.extend a b ignoreSpace
      if p.x == a.size && p.y == b.size then return p.rev.reverse
      extended := extended.insert k p
    f := advance extended a b
  throw "no complete edit path"

def script (before after : List String) (ignoreSpace := false) (budget := 4000000) :
    Except String (List Edit) :=
  match search before.toArray after.toArray ignoreSpace budget with
  | .error e => .error e
  | .ok edits =>
    if checks before after ignoreSpace edits then .ok edits
    else .error "inconsistent edit path"

end Vnpm.Diff
