import Std.Time
import Vnpm.Data.Binary

namespace Vnpm.Runtime

open Std.Time Binary

def uuid4 (bytes : ByteArray) : Option String := do
  guard (bytes.size == 16)
  let mut result := ""
  for b in bytes.data, i in [:16] do
    if [4, 6, 8, 10].contains i then result := result.push '-'
    let v := if i == 6 then b % 16 + 64 else if i == 8 then b % 64 + 128 else b
    result := result ++ hexByte v
  return result

def uuid : IO String := do
  let some value := uuid4 (← IO.getRandomBytes 16) | throw (IO.userError "UUID entropy unavailable")
  return value

def isoTime (timestamp : Timestamp) : String :=
  let date := DateTime.ofTimestampWithZone timestamp .UTC
  let ms := ("00" ++ toString date.millisecond.val).takeEnd 3
  (date.toISO8601String.dropEnd 1).toString ++ "." ++ ms.toString ++ "Z"

def nowISO : IO String := do return isoTime (← Timestamp.now)

end Vnpm.Runtime
