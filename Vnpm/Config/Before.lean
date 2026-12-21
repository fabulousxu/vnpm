import Vnpm.Data.Space
import Vnpm.Registry.ReleaseTime

namespace Vnpm.Config.Before

open Std.Time Registry

/-- An explicit offset is applied before constructing `utc`. The wall
    variant still needs the timezone rules of the invoking process. -/
inductive Moment where
  | utc (ms : Int)
  | wall (ms : Int)
  deriving Repr, BEq

def offset (rules : TimeZone.ZoneRules) (ms : Int) : Int :=
  let ts := Timestamp.ofMillisecondsSinceUnixEpoch (.ofInt ms)
  (rules.timezoneAt ts).offset.second.val * 1000

/-- For a repeated wall time choose its first occurrence. For a gap use
    the offset before the jump, advancing by the duration of the gap.
    The two samples assume at most one transition in the surrounding four days. -/
def localInstant (atTime : Int → Int) (ms : Int) : Int :=
  let prior := atTime (ms - 172800000)
  let later := atTime (ms + 172800000)
  if atTime (ms - prior) == prior || atTime (ms - later) != later then ms - prior
  else ms - later

def Moment.resolve (rules : TimeZone.ZoneRules) : Moment → Int
  | .utc ms => ms
  | .wall ms => localInstant (offset rules) ms

/-- nopt passes its Date object back to Date.parse. A negative year in
    the local Date.toString representation is rejected at this step. -/
def localYear (rules : TimeZone.ZoneRules) (ms : Int) : Int :=
  (DateTime.ofTimestamp (Timestamp.ofMillisecondsSinceUnixEpoch (.ofInt ms)) rules).year

structure Day where
  year : Nat
  month : Nat := 1
  day : Nat := 1
  iso : Bool := false
  deriving Repr, BEq

def shortYear (n : Nat) :=
  if n < 50 then n + 2000 else if n < 100 then n + 1900 else n

/-- Legacy numeric dates infer month/day/year when the first number is
    in 1..31, otherwise year/month/day. Four-digit ISO years are literal. -/
def components (fields : List Nat) (iso : Bool) : Option Day := do
  let n :: rest := fields | none
  guard (rest.length ≤ 2)
  let first := rest[0]?.getD 1
  let last := rest[1]?.getD 1
  let day := if iso then Day.mk n first last true
    else if n == 0 || n > 31 then Day.mk (shortYear n) first last false
    else Day.mk (shortYear last) n first false
  guard (day.year ≤ 9999 && 1 ≤ day.month && day.month ≤ 12 && 1 ≤ day.day && day.day ≤ 31)
  return day

def calendar (raw : String) (legacy := false) : Option Day := do
  let s := if raw.startsWith "-" || raw.startsWith "+" then (raw.drop 1).toString else raw
  let parts := ((s.replace "." "-").replace "/" "-").splitOn "-"
  let head :: rest := parts | none
  let iso := !legacy && raw == String.intercalate "-" parts && head.length == 4 &&
    rest.all (·.length == 2)
  components (← parts.mapM String.toNat?) iso

/-- Convert the time component to a millisecond offset from midnight.
    A clock without an explicit zone uses local time, even on an ISO date. -/
def clock (raw : String) : Option (Int × Bool) := do
  let part := (raw.takeWhile fun c => c.isDigit || c == ':' || c == '.').toString
  let suffix := (raw.drop part.length).toString
  let zone := if suffix.isEmpty then "Z"
    else if suffix.length == 5 && (suffix.startsWith "+" || suffix.startsWith "-") then
      (suffix.take 3).toString ++ ":" ++ (suffix.drop 3).toString
    else suffix
  let time := if part.length == 5 then part ++ ":00" else part
  if time.startsWith "24:" then
    guard ((time.take 8).toString == "24:00:00" &&
      (time.length == 8 || ((time.drop 8).toString.startsWith "." && time.length > 9 &&
        (time.drop 9).toString.toList.all (· == '0'))))
    return (← ReleaseTime.millis ("1970-01-02T00:00:00" ++ zone), !suffix.isEmpty)
  return (← ReleaseTime.millis ("1970-01-01T" ++ time ++ zone), !suffix.isEmpty)

/-- nopt may consume another option as a Date argument. V8's legacy
    reader ignores a leading non-calendar word before an equals sign.
    Such a calendar date has no ISO default UTC zone. -/
def assignment (input : String) : Option String := do
  let [label, rest] := input.splitOn "=" | none
  let pieces := (label.splitOn "-").filter (!·.isEmpty)
  let calendarWords := ["JAN","FEB","MAR","APR","MAY","JUN","JUL","AUG","SEP","OCT","NOV","DEC"]
  guard (!pieces.isEmpty && pieces.all (fun p => p.toList.all Char.isAlpha &&
    !calendarWords.contains (p.take 3).toString))
  guard (!rest.contains 'T')
  return JS.trim rest

def parse (raw : String) : Option Moment := do
  let s := (JS.trim raw).toUpper
  let legacy := assignment s
  let s := legacy.getD s
  let parts := (s.replace "T" " ").splitOn " "
  let date :: rest := parts | none
  -- Negative zero is not an ISO year. In a date with no time, V8 falls
  -- back to the legacy reader after discarding that signed component.
  guard (date != "-000000")
  let date ← if date.startsWith "-000000-" then do
      guard rest.isEmpty
      pure (date.drop 8).toString
    else pure date
  if (date.startsWith "-" || date.startsWith "+") && (date.drop 7).toString.startsWith "-" then
    if s.contains 'T' || s.endsWith "Z" || rest.isEmpty then
      return .utc (← ReleaseTime.millis s)
  let endsUTC := date.endsWith "Z"
  let day ← calendar (if endsUTC then (date.dropEnd 1).toString else date) legacy.isSome
  let (extra,absolute) ← match rest with
    | [] => pure (0, day.iso || endsUTC)
    | [time] =>
      guard (!endsUTC && !time.isEmpty)
      clock time
    | _ => none
  let year := ("000" ++ toString day.year).takeEnd 4
  let month := ("0" ++ toString day.month).takeEnd 2
  let start ← ReleaseTime.millis (year.toString ++ "-" ++ month.toString ++ "-01")
  let ms := start + (day.day - 1 : Nat) * 86400000 + extra
  return if absolute then .utc ms else .wall ms

end Vnpm.Config.Before
