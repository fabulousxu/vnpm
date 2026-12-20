import Vnpm.SemVer.RangeParse

namespace Vnpm.SemVer

def Relation.lower (op : Relation) := op == .gt || op == .ge
def Relation.upper (op : Relation) := op == .lt || op == .le
def Relation.inclusive (op : Relation) := op == .ge || op == .le

namespace Range

def impossible (c : Comparator) (includePre : Bool) : Bool :=
  if includePre then c.format == "<0.0.0-0" else c.format.startsWith "<0.0.0"

/-- This is node-semver's comparator intersection test. Its prerelease rules
    differ between an exact version and a pair of inequalities. -/
def compatible (a b : Comparator) (includePre : Bool) : Bool :=
  if a.op == .eq then matchesAll [b] a.target includePre
  else if b.op == .eq then matchesAll [a] b.target includePre
  else if impossible a includePre || impossible b includePre then false
  else if a.op.lower == b.op.lower then true
  else if a.target.format == b.target.format && a.op.inclusive && b.op.inclusive then true
  else cmp a.target b.target == (if a.op.lower then .lt else .gt)

def consistent (includePre : Bool) : List Comparator → Bool
  | [] => true
  | c :: cs => cs.all (compatible · c includePre) && consistent includePre cs

/-- The bundled Comparator treats a left wildcard as unconditional, but
    tests an exact left version against a wildcard range on the right. -/
def versusAny (pre : Bool) (c : Comparator) : Bool :=
  c.op != .eq || matchesAll [] c.target pre

def overlap (includePre : Bool) (a b : List Comparator) : Bool :=
  consistent includePre a && consistent includePre b &&
    (!b.isEmpty || a.all (versusAny includePre)) &&
    a.all (fun x => b.all (compatible x · includePre))

def intersects (a b : Range) : Bool :=
  a.alternatives.any (fun x => b.alternatives.any (overlap a.includePre x))

def minimum (includePre : Bool) : Comparator :=
  ⟨.ge, {major := 0, minor := 0, patch := 0, pre := if includePre then ["0"] else []}⟩

def outsideClause (v : Version) (greater : Bool) (clause : List Comparator) : Bool :=
  let dir := if greater then Ordering.gt else .lt
  let op := if greater then Relation.gt else .lt
  let same := if greater then Relation.ge else .le
  let first := clause.headD (minimum false)
  let (hi, lo) := clause.foldl (fun (hi, lo) c =>
    if cmp c.target hi.target == dir then (c, lo)
    else if cmp lo.target c.target == dir then (hi, c)
    else (hi, lo)) (first, first)
  if hi.op == op || hi.op == same then false
  else if lo.op == .eq || lo.op == op then cmp v lo.target == dir
  else if lo.op == same then cmp lo.target v != dir
  else true

def outside (r : Range) (v : Version) (greater : Bool) :=
  !r.test v && r.alternatives.all (outsideClause v greater)

structure Bounds where
  lower : Option Comparator := none
  upper : Option Comparator := none
  exact : List Version := []
  deriving Repr

/-- Replace an equal endpoint only when the new inequality is strict. -/
def stronger (a b : Comparator) (lower : Bool) : Bool :=
  let o := cmp a.target b.target
  o == (if lower then .gt else .lt) || (o == .eq && !a.op.inclusive && b.op.inclusive)

def Bounds.add (bounds : Bounds) (c : Comparator) : Bounds :=
  if c.op.lower then
    if bounds.lower.all (stronger c · true) then {bounds with lower := some c} else bounds
  else if c.op.upper then
    if bounds.upper.all (stronger c · false) then {bounds with upper := some c} else bounds
  else {bounds with exact := c.target :: bounds.exact}

def preCovered (endpoint : Comparator) (domain : List Comparator) : Bool :=
  endpoint.target.pre.isEmpty || (endpoint.op == .lt && endpoint.target.pre == ["0"]) ||
    domain.any (·.admitsPre endpoint.target)

def permits (limit : Comparator) (lower : Bool) (c : Comparator) : Bool :=
  if (if lower then c.op.lower else c.op.upper) then !stronger c limit lower
  else !limit.op.inclusive || c.test limit.target

/-- An inconsistent left-hand clause has no witness. Keep this separate
    from a consistent clause that the right-hand side fails to cover. -/
def simpleSubset (includePre : Bool) (left right : List Comparator) : Option Bool := do
  if left == right then return true
  if right.isEmpty && (left.isEmpty || includePre) then return true
  let sub := if left.isEmpty then [minimum includePre] else left
  let dom := if right.isEmpty then [minimum false] else right
  let b := sub.foldl Bounds.add {}
  guard (b.exact.length ≤ 1)
  let mut equal := false
  if let some lo := b.lower then
    if let some hi := b.upper then
      let order := cmp lo.target hi.target
      guard (order != .gt)
      equal := order == .eq
      guard (!equal || (lo.op.inclusive && hi.op.inclusive))
  if let some v := b.exact.head? then
    guard (b.lower.all (fun c => matchesAll [c] v includePre))
    guard (b.upper.all (fun c => matchesAll [c] v includePre))
    return dom.all (fun c => matchesAll [c] v includePre)
  if let some lo := b.lower then
    if !includePre && !preCovered lo dom then return false
    if !dom.all (permits lo true) then return false
    if b.upper.isNone && dom.any (·.op.upper) then return false
  if let some hi := b.upper then
    if !includePre && !preCovered hi dom then return false
    if !dom.all (permits hi false) then return false
    if b.lower.isNone && dom.any (·.op.lower) then return false
  return equal || !dom.any (·.op == .eq)

def subset (sub dom : Range) : Bool := Id.run do
  let mut saw := false
  for clause in sub.alternatives do
    let results := dom.alternatives.filterMap (simpleSubset sub.includePre clause)
    saw := saw || !results.isEmpty
    if saw && !results.contains true then return false
  return true

end Range

end Vnpm.SemVer
