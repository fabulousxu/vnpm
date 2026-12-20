import Vnpm.SemVer.Range

namespace Vnpm.SemVer.Range.Syntax

def wild (id : String) : Bool := ["", "x", "X", "*"].contains id

/-- Keep the original spelling until desugaring. For example, loose carets
    distinguish a literal 0 from a component spelled 00. -/
structure PartialVersion where
  major : String
  minor : String := ""
  patch : String := ""
  pre : String := ""
  deriving Repr, BEq

def numberOrX (part : String) (loose : Bool) : Bool :=
  !part.isEmpty && (wild part || (part.length ≤ 256 && part.toList.all Char.isDigit &&
    (loose || !part.startsWith "0" || part == "0")))

def readPartial (raw : String) (loose : Bool) : Option PartialVersion := do
  let body := (raw.dropWhile fun c => c == 'v' || c == '=' || c == ' ').toString
  let major :: rest := body.splitOn "." | none
  guard (numberOrX major loose)
  let minor :: tail := rest | return { major }
  guard (numberOrX minor loose)
  if tail.isEmpty then return { major, minor }
  let last := String.intercalate "." tail
  let digits := (last.takeWhile Char.isDigit).toString
  let patch := if digits.isEmpty then (last.take 1).toString else digits
  guard (numberOrX patch loose)
  let suffix := (last.drop patch.length).toString
  if suffix.isEmpty then return { major, minor, patch }
  if suffix.startsWith "-" then
    let pre := (suffix.drop 1).toString
    if (prerelease? loose pre).isSome then return { major, minor, patch, pre }
  guard (loose && (prerelease? true suffix).isSome)
  return { major, minor, patch, pre := suffix }

def splitOp (text : String) : Relation × String := Id.run do
  for (s, op) in [(">=", Relation.ge), ("<=", .le), (">", .gt), ("<", .lt), ("=", .eq)] do
    if text.startsWith s then return (op, (text.drop s.length).toString)
  return (.eq, text)

private def successor (s : String) : String := toString (s.toNat?.getD 0 + 1)

private def zero (includePre : Bool) : String := if includePre then "-0" else ""

def PartialVersion.lower (v : PartialVersion) (includePre : Bool) : String :=
  let z := zero includePre
  if wild v.minor then v.major ++ ".0.0" ++ z
  else if wild v.patch then v.major ++ "." ++ v.minor ++ ".0" ++ z
  else v.major ++ "." ++ v.minor ++ "." ++ v.patch ++
    (if v.pre.isEmpty then "" else "-" ++ v.pre)

def PartialVersion.nextMajor (v : PartialVersion) := successor v.major ++ ".0.0"

def PartialVersion.nextMinor (v : PartialVersion) := v.major ++ "." ++ successor v.minor ++ ".0"

def PartialVersion.nextPatch (v : PartialVersion) :=
  v.major ++ "." ++ v.minor ++ "." ++ successor v.patch

def PartialVersion.nextX (v : PartialVersion) :=
  if wild v.minor then v.nextMajor else v.nextMinor

def bounds (v : PartialVersion) (upper : String) (includePre : Bool) : List String :=
  [">=" ++ v.lower includePre, "<" ++ upper ++ "-0"]

def caret (v : PartialVersion) (includePre : Bool) : List String :=
  if wild v.major then [""]
  else
    let upper := if wild v.minor || v.major != "0" then v.nextMajor
      else if wild v.patch || v.minor != "0" then v.nextMinor else v.nextPatch
    bounds v upper includePre

def tilde (v : PartialVersion) (includePre : Bool) : List String :=
  if wild v.major then [""] else bounds v v.nextX includePre

def xRange (v : PartialVersion) (op : Relation) (raw : String) (includePre : Bool) : List String :=
  if (wild v.major && !wild v.minor) || (wild v.minor && !wild v.patch) then [raw]
  else if wild v.major then [if op == .gt || op == .lt then "<0.0.0-0" else ""]
  else if !wild v.patch then [raw]
  else match op with
    | .eq => bounds v v.nextX includePre
    | .gt => [">=" ++ v.nextX ++ zero includePre]
    | .ge => [">=" ++ v.lower includePre]
    | .le => ["<" ++ v.nextX ++ "-0"]
    | .lt => ["<" ++ v.lower true]

def expand (text : String) (loose includePre : Bool) : List String := Id.run do
  for marker in ["~>", "~", "^"] do
    if text.startsWith marker then
      let some v := readPartial (text.drop marker.length).toString loose | return [text]
      return if marker == "^" then caret v includePre else tilde v includePre
  let (op, raw) := splitOp text
  let some v := readPartial raw loose | return [text]
  return xRange v op text includePre

def hyphen (fromText toText : String) (loose includePre : Bool) : Option (List String) := do
  let left ← readPartial fromText loose
  let right ← readPartial toText loose
  let lo := if wild left.major then ""
    else if wild left.minor || wild left.patch then ">=" ++ left.lower includePre
    else ">=" ++ fromText ++ (if left.pre.isEmpty then zero includePre else "")
  let hi := if wild right.major then ""
    else if wild right.minor || wild right.patch then "<" ++ right.nextX ++ "-0"
    else if !right.pre.isEmpty then "<=" ++ right.lower false
    else if includePre then "<" ++ right.nextPatch ++ "-0"
    else "<=" ++ toText
  return [lo, hi]

end Vnpm.SemVer.Range.Syntax
