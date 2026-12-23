namespace Vnpm.Punycode

/-- Base-36 digits are letters first. The threshold is clamped so
    every continuation consumes at least one and emits a digit < 36. -/
def digit (n : Nat) := Char.ofNat (if n < 26 then 97+n else 48+(n-26))

def threshold (k bias : Nat) := min 26 (max 1 (k-bias))

def encodeDelta (q k bias : Nat) : String :=
  let t := threshold k bias
  if _stop : q < t then String.singleton (digit q)
  else
    let code := t + (q-t) % (36-t)
    String.singleton (digit code) ++ encodeDelta ((q-t)/(36-t)) (k+36) bias
termination_by q
decreasing_by
  apply Nat.lt_of_le_of_lt (Nat.div_le_self _ _)
  have positive : 0 < threshold k bias := by unfold threshold; omega
  exact Nat.sub_lt (Nat.lt_of_lt_of_le positive (Nat.le_of_not_lt _stop)) positive

def adjust (d : Nat) : Nat :=
  if d > 455 then 36 + adjust (d/35)
  else 36*d/(d+38)
termination_by d
decreasing_by omega

def adapt (delta count : Nat) (first : Bool) :=
  let d := if first then delta/700 else delta/2
  adjust (d + d/count)

structure State where
  output : String
  count : Nat
  delta : Nat := 0
  bias : Nat := 72
  deriving Repr, BEq

def visit (basic next : Nat) (s : State) (n : Nat) : State :=
  if n < next then { s with delta := s.delta + 1 }
  else if n == next then
    { output := s.output ++ encodeDelta s.delta 36 s.bias
      count := s.count+1
      bias := adapt s.delta (s.count+1) (s.count == basic) }
  else s

/-- The basic characters are copied in input order. Process distinct
    non-basic code points in increasing order and encode every occurrence
    at its position relative to the characters already represented. -/
def encode (input : String) : String := Id.run do
  let chars := input.toList
  let basic := chars.filter (·.toNat < 128)
  let points := chars.map Char.toNat
  let others := (points.filter (· ≥ 128)).eraseDups.mergeSort
  let initial := String.ofList basic ++ if basic.isEmpty then "" else "-"
  let mut s := State.mk initial basic.length 0 72
  let mut lower := 128
  for next in others do
    s := { s with delta := s.delta + (next - lower) * (s.count + 1) }
    s := points.foldl (visit basic.length next) s
    s := { s with delta := s.delta + 1 }
    lower := next + 1
  return s.output

end Vnpm.Punycode
