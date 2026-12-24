namespace Vnpm.Brace

def maxTerms := 100000
def maxText := 4000000

private def padded (s : String) : Bool :=
  let body := (s.dropPrefix "-").toString
  body.startsWith "0" && body.length > 1

private def digits (width : Nat) (x : Int) : String :=
  let s := toString x.natAbs
  let sign := if x < 0 then "-" else ""
  sign ++ String.ofList (List.replicate (width - sign.length - s.length) '0') ++ s

private def letters (s : String) : Option Int := do
  let [c] := s.toList | none
  guard c.isAlpha
  return c.toNat

def count (a b : Int) (step : Nat) : Nat := (a-b).natAbs / step + 1

def point (a b : Int) (step index : Nat) : Int :=
  let delta := Int.ofNat (index * step)
  if a ≤ b then a + delta else a - delta

/-- Return no expansion for non-ranges. A range exceeding the resource
    cap is not expanded. -/
def sequence (s : String) : Option (List String) := do
  let left :: right :: rest := s.splitOn ".." | none
  let step ← match rest with
    | [] => some 1
    | [delta] => delta.toInt?.map fun v => max 1 v.natAbs
    | _ => none
  let numeric := left.toInt?.isSome
  let read := if numeric then String.toInt? else letters
  let a ← read left
  let b ← read right
  let count := count a b step
  let width := max left.length right.length
  if count > maxTerms || count * width > maxText then return []
  let pad := numeric && (padded left || padded right || rest.any padded)
  return (List.range count).map fun (i : Nat) =>
    let n := point a b step i
    if numeric then digits (if pad then width else 0) n
    else if n == 92 then ""
    else String.singleton (Char.ofNat n.toNat)

structure Frame where
  start : Nat
  commas : List Nat := []

structure Group where
  left : String
  choices : List String
  right : String
  isSequence : Bool

private def slice (cs : Array Char) (a b : Nat) := String.ofList (cs.extract a b).toList

private def choices (cs : Array Char) (f : Frame) (stop : Nat) : Option (List String) := do
  if f.commas.isEmpty then return ← sequence (slice cs (f.start+1) stop)
  let mut prior := f.start+1
  let mut result := []
  for k in f.commas.reverse ++ [stop] do
    result := slice cs prior k :: result
    prior := k+1
  return result.reverse

/-- The first completed, expandable inner group is visited first. Escaped
    commas stay in their branch until the segment parser unescapes them. -/
def group (raw : String) : Option Group := Id.run do
  if !raw.contains '{' then return none
  let cs := raw.toList.toArray
  let mut escaped := false
  let mut stack : List Frame := []
  for c in cs, i in [:cs.size] do
    if escaped then
      escaped := false
      continue
    if c == '\\' then escaped := true
    if c == '{' then stack := {start := i} :: stack
    let frame :: rest := stack | continue
    if c == ',' then stack := {frame with commas := i :: frame.commas} :: rest
    if c == '}' then
      stack := rest
      if frame.start > 0 && cs[frame.start-1]? == some '$' then continue
      let some options := choices cs frame i | continue
      return some ⟨slice cs 0 frame.start, options, slice cs (i+1) cs.size, frame.commas.isEmpty⟩
  return none

def expand (pattern : String) : List String := Id.run do
  let mut pending := [pattern]
  let mut done := []
  let mut cost := pattern.length
  let mut total := 1
  let mut allowEmpty := false
  for k in [:maxTerms * 2] do
    let s :: rest := pending | return done.reverse
    match group s with
    | none =>
      if allowEmpty || !s.isEmpty then done := s :: done
      pending := rest
    | some g =>
      -- Only a top-level sequence can contribute an empty result (the
      -- backslash between Z and a). Empty comma alternatives drop out.
      if k == 0 then allowEmpty := g.isSequence && g.left.isEmpty && g.right.isEmpty
      let n := g.choices.length
      total := total + n - 1
      let size := n * (g.left.length + g.right.length)
      cost := cost + size + g.choices.foldl (fun t word => t + word.length) 0
      if n == 0 || cost > maxText || total > maxTerms then return []
      pending := g.choices.map (fun part => g.left ++ part ++ g.right) ++ rest
  return []

end Vnpm.Brace
