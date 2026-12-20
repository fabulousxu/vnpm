import Vnpm.Audit.Ranges

namespace Vnpm.Audit.Survey

/-- npm distinguishes a tested answer from a version marked by inference. -/
structure Marks where
  observed : Std.HashMap String Bool := {}
  affected : Std.HashSet String := {}
  deriving Inhabited

def Marks.mark (m : Marks) (v : String) : Marks :=
  {m with affected := m.affected.insert v}

def Marks.answer (m : Marks) (v : String) (check : String → Bool) :=
  match m.observed[v]? with
  | some b => b
  | none => m.affected.contains v || check v

def Marks.record (m : Marks) (v : String) (result : Bool) :=
  let m := if result then m.mark v else m
  {m with observed := m.observed.insert v result}

abbrev SurveyM := StateM Marks

def test (f : String → Bool) (v : String) : SurveyM Bool := do
  let result := (← get).answer v f
  modify (·.record v result)
  return result

def markAll (xs : List String) : SurveyM Unit :=
  modify (fun m => xs.foldl Marks.mark m)

def pre (s : String) := s.contains '-'

def firstStable (xs : List String) : Nat :=
  let k := xs.findIdx (!pre ·)
  if k == xs.length then 0 else k

def lastStable (xs : List String) (h : Nat) : Nat :=
  let last := xs.length - 1
  let k := last - xs.reverse.findIdx (!pre ·)
  if k ≤ h then last else k

def dropCount (xs : List String) := xs.findIdx (!pre ·)

def left (xs : List String) :=
  if pre (xs.headD "") then xs else xs.take (xs.length - dropCount xs.reverse)

def right (xs : List String) :=
  if pre (xs.getLast?.getD "") then xs else xs.drop (dropCount xs)

theorem left_bound (xs : List String) : (left xs).length ≤ xs.length := by
  unfold left
  split <;> simp

theorem right_bound (xs : List String) : (right xs).length ≤ xs.length := by
  unfold right
  split <;> simp

/-- Divide at the original midpoint, testing the ends of each half before
    trimming prerelease runs. Each recursive call has strictly fewer entries. -/
def visit (f : String → Bool) (xs : List String) : SurveyM Unit := do
  if xs.isEmpty then return
  let h := firstStable xs
  let t := lastStable xs h
  let head ← test f (xs.headD "")
  if head then markAll (xs.take h)
  let tail ← test f (xs.getLast?.getD "")
  if tail then markAll (xs.drop (t+1))
  let a ← test f (xs[h]?.getD "")
  let b ← test f (xs[t]?.getD "")
  if a && b then
    markAll ((xs.drop h).take (t-h))
    return
  if t < h+2 then return
  if _bound : xs.length ≥ 2 then
    let mid := xs.length / 2
    let l := xs.take mid
    let r := xs.drop mid
    if !pre (l.headD "") then
      if ← test f (l.getLast?.getD "") then markAll (l.drop (left l).length)
    if !pre (r.getLast?.getD "") then
      if ← test f (r.headD "") then markAll (r.take (dropCount r))
    visit f (left l)
    visit f (right r)
termination_by xs.length
decreasing_by
  · apply Nat.lt_of_le_of_lt (left_bound _)
    simp only [List.length_take]
    omega
  · apply Nat.lt_of_le_of_lt (right_bound _)
    simp only [List.length_drop]
    omega

open SemVer

def addVersion (v : Version) : List (List Version) → List (List Version)
  | [] => [[v]]
  | g :: rest =>
    let next := g.headD v
    if next.major == v.major && next.minor == v.minor then (v :: g) :: rest
    else [v] :: g :: rest

def groups (xs : List Version) := xs.foldr addVersion []

def run (f : String → Bool) (xs : List String) (existing : List String) : Except String Marks := do
  let some parsed := xs.mapM (SemVer.parse · true)
    | throw "Cannot read properties of null (reading 'major')"
  let surveyed := groups (parsed.mergeSort (fun a b => (cmpBuild a b).isLE))
  let check := surveyed.forM fun g => visit f (g.map Version.format)
  return (check.run {affected := Std.HashSet.ofList existing}).2

end Vnpm.Audit.Survey
