import Vnpm.Data.Json
import Vnpm.Data.Utf16

namespace Vnpm.JsonContext

/-- V8 clips error excerpts by UTF-16 units, including through a pair.
    The enhanced parser quotes isolated units. Node writing the plain
    exception to a UTF-8 stream substitutes U+FFFD instead. -/
def hex (n : Nat) : String :=
  let digits := "0123456789ABCDEF".toList
  String.ofList ([4096,256,16,1].map fun scale => digits[n / scale % 16]?.getD '0')

def point (quoted : Bool) (n : Nat) : String :=
  if 0xd800 ≤ n ∧ n < 0xe000 then
    if quoted then "\\u" ++ (hex n).toLower else "\uFFFD"
  else
    let s := String.singleton (Char.ofNat n)
    if quoted then (((Json.quote s).drop 1).dropEnd 1).toString else s

def render (quoted : Bool) : List Nat → String
  | [] => ""
  | [n] => point quoted n
  | n :: m :: rest =>
    match Escape.scalar n m with
    | some u => point quoted u ++ render quoted rest
    | none => point quoted n ++ render quoted (m :: rest)

def window (xs : List Nat) (pos radius : Nat) :=
  let start := pos - radius
  (xs.drop start).take (pos + radius - start)

def context (input : String) (pos radius : Nat) (quoted : Bool) :=
  let xs := Utf16.units input
  -- V8 uses its middle-of-input branch at exactly 10 leading units.
  -- The enhanced parser instead marks only a nonempty omitted prefix.
  let left := if pos > radius || (!quoted && pos == radius) then "..." else ""
  let right := if pos + radius < xs.length then "..." else ""
  if quoted then
    let lead := if left.isEmpty && right.isEmpty then "" else "near "
    lead ++ "\"" ++ left ++ render true (window xs pos radius) ++ right ++ "\""
  else if xs.length ≤ 2 * radius then "\"" ++ input ++ "\""
  else left ++ "\"" ++ render false (window xs pos radius) ++ "\"" ++ right

def token (c : Char) (enhanced : Bool) :=
  let n := (Utf16.units (String.singleton c)).headD 0
  let code := if n < 256 then ((hex n).drop 2).toString else hex n
  if enhanced then "\"" ++ point true n ++ "\" (0x" ++ code ++ ")"
  else "'" ++ point false n ++ "'"

end Vnpm.JsonContext
