import Std.Time

namespace Vnpm.Registry.ReleaseTime

open Std.Time

/-- ISO registry timestamps, date-only UTC cutoffs and numeric zone offsets.
    Milliseconds are truncated as in JavaScript Date. -/
def millis (raw : String) : Option Int := do
  let text := raw.trimAscii.toString
  let text := if text.length == 10 then text ++ "T00:00:00Z" else text
  let base := (text.take 19).toString
  let tail := (text.drop 19).toString
  let frac := if tail.startsWith "." then ((tail.drop 1).takeWhile Char.isDigit).toString else ""
  guard (!tail.startsWith "." || !frac.isEmpty)
  let offset := if frac.isEmpty then tail else (tail.drop (1 + frac.length)).toString
  let zone := if offset.isEmpty then "Z" else offset
  let dt ← (DateTime.fromISO8601String (base ++ zone)).toOption
  let n ← ((frac ++ "000").take 3).toString.toNat?
  return dt.toTimestamp.toMillisecondsSinceUnixEpoch.val + n

def fromMillis (ms : Int) : DateTime :=
  DateTime.ofTimestampWithZone (Timestamp.ofMillisecondsSinceUnixEpoch (.ofInt ms)) .UTC

def iso (ms : Int) : String :=
  let d := fromMillis ms
  let frac := ("00" ++ toString d.millisecond.val).takeEnd 3
  (d.toISO8601String.dropEnd 1).toString ++ "." ++ frac.toString ++ "Z"

def two (n : Int) : String := (("0" ++ toString n).takeEnd 2).toString

def format (dt : DateTime) : String :=
  let date := s!"{dt.month.val}/{dt.day.val}/{dt.year}"
  let hour := (dt.hour.val + 11) % 12 + 1
  let ampm := if dt.hour.val < 12 then "AM" else "PM"
  s!"{date}, {hour}:{two dt.minute.val}:{two dt.second.val} {ampm}"

/-- The pure selection oracle defaults to the en-US, UTC diagnostic format. -/
def display (ms : Int) : String := format (fromMillis ms)

end Vnpm.Registry.ReleaseTime
