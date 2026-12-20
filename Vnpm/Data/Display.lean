namespace Vnpm.Display

/-- One decimal place after binary64 division. Round the quotient to the
    nearest 53-bit significand (ties to even), then apply JS toFixed's tie rule. -/
def decimal (n divisor : Nat) : String :=
  let shift := 52 - Nat.log2 (n / divisor)
  let scale := 2 ^ shift
  let q := n * scale / divisor
  let r := n * scale % divisor
  let rounded := q + if 2*r > divisor || (2*r == divisor && q % 2 == 1) then 1 else 0
  let tenths := (rounded * 20 + scale) / (2 * scale)
  s!"{tenths/10}.{tenths%10}"

def bytes (n : Nat) (space := true) : String :=
  let sep := if space then " " else ""
  if n < 1000 then toString n ++ sep ++ "B"
  else if n < 999950 then decimal n 1000 ++ sep ++ "kB"
  else if n < 999950000 then decimal n 1000000 ++ sep ++ "MB"
  else decimal n 1000000000 ++ sep ++ "GB"

def relative (now stamp : Int) : String := Id.run do
  let mut delta := ((now - stamp).natAbs + 500) / 1000
  let day := 86400
  if day < delta && delta < day * 7 then
    delta := ((now - stamp / 86400000 * 86400000).natAbs + 500) / 1000
  let ago := now >= stamp
  let suffix := if ago then " ago" else " from now"
  if delta < 30 then return "just now"
  if delta < 60 then return s!"{delta} seconds" ++ suffix
  if delta < 120 then return "a minute" ++ suffix
  if delta < 3600 then return s!"{delta/60} minutes" ++ suffix
  if delta < 7200 then return "an hour" ++ suffix
  if delta < day then return s!"{delta/3600} hours" ++ suffix
  if delta < 2*day then return if ago then "yesterday" else "tomorrow"
  if delta < 7*day then return s!"{delta/day} days" ++ suffix
  if delta < 14*day then return "a week" ++ suffix
  if delta < 30*day then return s!"{delta/(7*day)} weeks" ++ suffix
  if delta < 60*day then return "a month" ++ suffix
  if delta < 365*day then return s!"{delta/(30*day)} months" ++ suffix
  if delta < 730*day then return "a year" ++ suffix
  return "over a year" ++ suffix

end Vnpm.Display
