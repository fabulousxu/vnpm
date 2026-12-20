import Vnpm.SemVer.Version

namespace Vnpm.SemVer

/-- Locate a complete digit run with at most 16 digits, skipping longer
    runs in their entirety. Tags may have arbitrary non-version text. -/
private def firstDigits : List Char → List Char → Option (String × String)
  | [], acc => if 0 < acc.length && acc.length ≤ 16 then some (String.ofList acc.reverse, "") else none
  | c :: rest, acc =>
    if c.isDigit then firstDigits rest (c :: acc)
    else if 0 < acc.length && acc.length ≤ 16 then
      some (String.ofList acc.reverse, String.ofList (c :: rest))
    else firstDigits rest []

private def component (suffix : String) : String × String := Id.run do
  if !suffix.startsWith "." then return ("0", suffix)
  let body := suffix.drop 1
  let digits := (body.takeWhile Char.isDigit).toString
  if digits.isEmpty || digits.length > 16 then return ("0", suffix)
  return (digits, (body.drop digits.length).toString)

private def captureIds (suffix lead : String) (pre : Bool) : String × String := Id.run do
  if !suffix.startsWith lead then return ("", suffix)
  let body := (suffix.drop 1).toString
  let ids := (body.takeWhile fun c => c.isAlphanum || c == '-' || c == '.').toString.splitOn "."
  let valid := ids.takeWhile fun part =>
    identifier part && (!pre || !part.startsWith "0" || part == "0" || part.toNat?.isNone)
  if valid.isEmpty then return ("", suffix)
  let part := String.intercalate "." valid
  return (lead ++ part, (body.drop part.length).toString)

/-- Leftmost coercion as used by libnpmversion. The grammar for identifying
    a prerelease in a tag is strict even if the final parse is loose. -/
def coerce (text : String) (loose := false) (includePre := false) : Option Version := do
  let (major, rest) ← firstDigits text.toList []
  let (minor, rest) := component rest
  let (patch, rest) := component rest
  let core := s!"{major}.{minor}.{patch}"
  if !includePre then return ← parse core loose
  let (pre, rest) := captureIds rest "-" true
  let (build, _) := captureIds rest "+" false
  parse (core ++ pre ++ build) loose

def tagVersion (tag : String) : Option String :=
  (coerce tag true true).map Version.format

end Vnpm.SemVer
