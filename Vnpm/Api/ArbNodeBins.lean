import Vnpm.Api.ArbDecision
import Vnpm.Package.Manifest

namespace Vnpm.Api.ArbNodeBins
open ArbDecision

/-- npm-normalize-package-bin first takes the basename and only then
    interprets dot components. It never turns a directory name into a bin. -/
def leaf (path : String) : String :=
  let raw := (path.dropEndWhile (· == '/')).toString
  (raw.splitOn "/").getLast?.getD ""

def key (name : String) : String :=
  leaf ((name.replace "\\" "/").replace ":" "/")

def permitted (name : String) : Bool :=
  !name.isEmpty && name != "." && name != ".." && name != "__proto__"

def entry (name value : String) : Option (String × Json) := do
  let base := key name
  guard (permitted base)
  guard (!(Config.Path.components (value.replace "\\" "/")).isEmpty)
  return (base,.str value)

def names (pairs : List (String × String)) :=
  (Json.object (pairs.filterMap fun p => entry p.1 p.2)).fields.map Prod.fst

/-- Legacy manual paths are all-or-nothing. The expression used by
    bin-links requires one non-line-break character before the section. -/
def page (value : Json) : Option (String × String) := do
  let path ← value.string?
  let stem := if path.endsWith ".gz" then (path.dropEnd 3).toString else path
  let parts := stem.splitOn "."
  let digits ← parts.getLast?
  guard (!digits.isEmpty && digits.toList.all Char.isDigit)
  let prior ← (String.intercalate "." parts.dropLast).toList.getLast?
  guard (!['\n','\r',Char.ofNat 0x2028,Char.ofNat 0x2029].contains prior)
  let suffix := if leaf stem == "." ++ digits then "" else digits
  return ("man" ++ suffix,leaf path)

def includeManuals (top windows : Bool) := top && !windows

def suffixes (windows : Bool) := if windows then ["",".cmd",".ps1"] else [""]

def folder (top windows : Bool) :=
  if !top then ".bin" else if windows then "" else "bin"

def skip : Tree String Bool :=
  .ask "top" (.ask "global" (.leaf false) (.leaf true)) (.leaf false)

def parseEntry : Json → Option (String × String)
  | .arr [.str name,.str path] => some (name,path)
  | _ => none

def plan : Json → Result
  | .null => .ok (skip.encode id Json.bool)
  | .arr [.str "page",.str path] => .ok <|
    match page (.str path) with
    | some (dir,name) => .arr [.str dir,.str name]
    | none => .null
  | .arr [.bool top,.bool windows,.arr raw] => do
    let some pairs := raw.mapM parseEntry | throw invalid
    return .arr [.str (folder top windows),.arr ((names pairs).map Json.str),
      .arr ((suffixes windows).map Json.str),.bool (includeManuals top windows)]
  | _ => .error invalid

end Vnpm.Api.ArbNodeBins
