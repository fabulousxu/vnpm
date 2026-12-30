import Vnpm.SemVer.Relations

namespace Vnpm.SemVer.Range

/-- node-semver's intersects throws on an invalid comparator. Report
    the first bad token in the first invalid argument. -/
def badComparator (text : String) : String :=
  let terms := (text.splitOn "||").flatMap (tokens · false false)
  (terms.find? fun s => (parse s).isNone).getD text

def checkedIntersection (left right : String) : Except String Bool :=
  match parse left with
  | none => .error (badComparator left)
  | some a =>
    match parse right with
    | none => .error (badComparator right)
    | some b => .ok (a.intersects b)

end Vnpm.SemVer.Range
