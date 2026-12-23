import Vnpm.Data.Space

namespace Vnpm.Config.Before.Legacy

/-- Fields of the date accepted by nopt's legacy Date reader. A missing
    offset still needs time zone rules, even for a numeric date. -/
structure Time where
  hour : Nat := 0
  minute : Nat := 0
  second : Nat := 0
  millis : Nat := 0
  deriving Repr, BEq

inductive Missing where
  | minute
  | second
  deriving Repr, BEq

structure Parts where
  fields : List Nat := []
  month : Option Nat := none
  clock : Option Time := none
  missing : Option Missing := none
  pm : Option Bool := none
  zone : Option Int := none
  deriving Repr, BEq

def months := ["JAN","FEB","MAR","APR","MAY","JUN","JUL","AUG","SEP","OCT","NOV","DEC"]

def namedMonth (name : String) : Option Nat :=
  let index := months.idxOf (name.take 3).toString
  if index < 12 then some (index + 1) else none

def offsetMinutes : String → Option Int
  | "Z" | "UT" | "UTC" | "GMT" => some 0
  | "EDT" => some (-240)
  | "EST" | "CDT" => some (-300)
  | "CST" | "MDT" => some (-360)
  | "MST" | "PDT" => some (-420)
  | "PST" => some (-480)
  | _ => none

/-- The 12-hour reader accepts 0 as a synonym for 12. The 24-hour
    reader accepts 24 only for the following midnight. -/
def Time.elapsed (t : Time) (pm : Option Bool) : Option Nat := do
  let hour ← match pm with
    | some afternoon => do
      guard (t.hour ≤ 12)
      pure (t.hour % 12 + if afternoon then 12 else 0)
    | none => pure t.hour
  guard (t.minute < 60 ∧ t.second < 60 ∧ t.millis < 1000)
  let sub := (t.minute * 60 + t.second) * 1000 + t.millis
  guard (hour < 24 ∨ (hour = 24 ∧ sub = 0))
  return hour * 3600000 + sub

private inductive Token where
  | number (digits : String)
  | word (name : String)
  | punct (ch : Char)
  deriving BEq

/-- Keep separators between words, so that a clock immediately followed
    by a word is distinguishable from a space before a zone or AM/PM.
    Skip nested parenthesized comments, retaining the opening boundary. -/
private def lex (s : String) : List Token := Id.run do
  let mut tokens : List Token := []
  let mut depth := 0
  for ch in s.toList do
    if ch == '(' then
      if depth == 0 then tokens := .punct '(' :: tokens
      depth := depth + 1
    else if depth > 0 then
      if ch == ')' then depth := depth - 1
    else if ch.isDigit then
      tokens := match tokens with
        | .number text :: ts => .number (text.push ch) :: ts
        | ts => .number (String.singleton ch) :: ts
    else if ch.isAlpha || (ch.toNat > 127 && !JS.whitespace ch) then
      tokens := match tokens with
        | .word text :: ts => .word (text.push ch) :: ts
        | ts => .word (String.singleton ch) :: ts
    else tokens := .punct ch :: tokens
  return tokens.reverse

private def decimal (digits : String) : Nat :=
  let main := ((digits.dropWhile (· == '0')).take 9).toString
  main.toNat?.getD 0

private def addField (p : Parts) (n : Nat) : Option Parts := do
  guard (p.fields.length < 3)
  return { p with fields := p.fields ++ [n] }

private def afterClock : List Token → Bool
  | [] | .word "Z" :: _ => true
  | .punct c :: _ => JS.whitespace c || c == '+' || c == '-'
  | _ => false

/-- A final number too large for a minute or second is consumed as a
    calendar field by the legacy reader. All three date slots may
    already be occupied. An intervening colon forces a time component. -/
private def readClock (p : Parts) (hour : Nat) (ts : List Token) : Option (Parts × Nat) := do
  guard p.clock.isNone
  let (minute,i) := match ts with
    | .number d :: _ => (decimal d, 1)
    | _ => (0, 0)
  let seconds := (ts.drop i).head? == some (.punct ':')
  let (second,j) := if seconds then
      match ts.drop (i+1) with
      | .number d :: _ => (decimal d, i+2)
      | _ => (0, i+1)
    else (0, i)
  let (millis,k) ← match ts.drop j with
    | .punct '.' :: .number d :: _ => do
      guard (seconds && j == i+2)
      pure (decimal ((d ++ "000").take 3).toString, j+2)
    | rest => do
      guard (afterClock rest)
      pure (0, j)
  let last := if seconds then second else minute
  let p ← if last > 59 then addField p last else pure p
  let missing := if seconds then
      if second > 59 || j == i+1 then some Missing.second else none
    else if minute > 59 || i == 0 then some Missing.minute else none
  let minute := if !seconds && minute > 59 then 0 else minute
  let second := if second > 59 then 0 else second
  return ({ p with clock := some ⟨hour,minute,second,millis⟩, missing }, k)

private def readOffset (p : Parts) (neg : Bool) (digits : String) (ts : List Token) :
    Option (Parts × Nat) := do
  let n := decimal digits
  let (p,minutes,k) ← match ts with
    | .punct ':' :: .number m :: _ => do
      let minute := decimal m
      if minute < 60 then pure (p,n*60 + minute,2)
      else pure (← addField p minute,n*60,2)
    | _ => do
      guard (digits.length ≤ 4)
      pure (p,if digits.length ≤ 2 then n*60 else n / 100 * 60 + n % 100,0)
  guard (minutes * 60 ≤ 2147483647)
  let signed := if neg then -(minutes : Int) else (minutes : Int)
  return ({ p with zone := some signed }, k)

/-- Each step consumes its head and optionally a suffix of that token
    (e.g. the minutes and seconds following a colon). -/
private def step (p : Parts) (t : Token) (ts : List Token) : Option (Parts × Nat) := do
  let seen := !p.fields.isEmpty || p.clock.isSome
  let hyphen := if ts.head? == some (.punct '-') then 1 else 0
  match t with
  | .number digits =>
    if let .punct ':' :: rest := ts then
      let (p,count) ← readClock p (decimal digits) rest
      return (p,count+1)
    let n := decimal digits
    if let some field := p.missing then
      if n < 60 then
        guard (afterClock ts)
        let t ← p.clock
        let time := match field with
          | .minute => { t with minute := n }
          | .second => { t with second := n }
        return ({ p with clock := some time, missing := none },0)
    return (← addField p n,hyphen)
  | .word name =>
    if let some m := namedMonth name then return ({ p with month := some m },hyphen)
    if p.clock.isSome && (name == "AM" || name == "PM") then
      return ({ p with pm := some (name == "PM") },0)
    if seen then
      let minutes ← offsetMinutes name
      return ({ p with zone := some minutes },0)
    guard (!(ts.head?.any (· matches .number _)))
    return (p,0)
  | .punct ch =>
    if ch == '+' || ch == '-' then
      if p.clock.isSome || p.zone == some 0 then
        let .number digits :: rest := ts | none
        let (p,count) ← readOffset p (ch == '-') digits rest
        return (p,count+1)
      guard (!seen)
    guard (!seen || ch != ')')
    return (p,0)

private def scan (p : Parts) : List Token → Option Parts
  | [] => some p
  | t :: ts => do
    let (next,n) ← step p t ts
    scan next (ts.drop n)
termination_by tokens => tokens.length
decreasing_by simp; omega

def parse (s : String) : Option Parts := scan {} (lex s)

end Vnpm.Config.Before.Legacy
