import Std.Time

namespace Vnpm.Registry.ReleaseTime

open Std.Time

/-- ISO registry timestamps, date-only UTC cutoffs and numeric zone offsets.
    Milliseconds are truncated as in JavaScript Date. -/
def millis (raw : String) : Option Int := do
  let text := raw.trimAscii.toString
  let signed := text.startsWith "-" || text.startsWith "+"
  if signed then
    guard ((text.drop 7).toString.startsWith "-" && !text.startsWith "-000000-")
  let dayLen := if signed then 13 else 10
  let text := if text.length == dayLen then text ++ "T00:00:00Z" else text
  let base := (text.take (dayLen + 9)).toString
  let tail := (text.drop (dayLen + 9)).toString
  let frac := if tail.startsWith "." then ((tail.drop 1).takeWhile Char.isDigit).toString else ""
  guard (!tail.startsWith "." || !frac.isEmpty)
  let offset := if frac.isEmpty then tail else (tail.drop (1 + frac.length)).toString
  let zone := if offset.isEmpty then "Z" else offset
  let dt ← (DateTime.fromISO8601String (base ++ zone)).toOption
  let n ← ((frac ++ "000").take 3).toString.toNat?
  let ms := dt.toTimestamp.toMillisecondsSinceUnixEpoch.val + n
  guard (ms.natAbs ≤ 8640000000000000)
  return ms

def fromMillis (ms : Int) : DateTime :=
  DateTime.ofTimestampWithZone (Timestamp.ofMillisecondsSinceUnixEpoch (.ofInt ms)) .UTC

def iso (ms : Int) : String :=
  let d := fromMillis ms
  let frac := ("00" ++ toString d.millisecond.val).takeEnd 3
  let base := (d.toISO8601String.dropEnd 1).toString
  let text := if d.year < 0 || d.year > 9999 then
      let sign := if d.year < 0 then "-" else "+"
      sign ++ (("00000" ++ toString d.year.natAbs).takeEnd 6).toString
        ++ (base.takeEnd 15).toString
    else base
  text ++ "." ++ frac.toString ++ "Z"

def two (n : Int) : String := (("0" ++ toString n).takeEnd 2).toString

def format (dt : DateTime) : String :=
  let date := s!"{dt.month.val}/{dt.day.val}/{dt.year}"
  let hour := (dt.hour.val + 11) % 12 + 1
  let ampm := if dt.hour.val < 12 then "AM" else "PM"
  s!"{date}, {hour}:{two dt.minute.val}:{two dt.second.val} {ampm}"

/-- The pure selection oracle defaults to the en-US, UTC diagnostic format. -/
def display (ms : Int) : String := format (fromMillis ms)

end Vnpm.Registry.ReleaseTime
