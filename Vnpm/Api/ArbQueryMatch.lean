import Vnpm.Api.ArbQueryPlan
import Vnpm.Graph.Query.Match
import Vnpm.Data.PathGlob

namespace Vnpm.Api.ArbQueryMatch
open Graph.Query

def operators : List String := ["=","~=","*=","|=","^=","$="]

/-- JS performs ECMAScript case conversion before sending the two strings,
    while the graph and live APIs share the operator implementation. -/
def testAttr (op expected actual : String) : Result :=
  if operators.contains op then
    .ok (.bool (Matcher.accepts {property := "", op, value := expected} (.str actual)))
  else .error invalid

def invalidRange (value : String) : Error :=
  {message := "`" ++ value ++ "` is not a valid semver version or range", code := "EQUERYINVALIDSEMVER"}

def warning := "usage of :semver() with no parameters is deprecated"

def validate (expr : String) : Result :=
  if expr.isEmpty then .ok (.str warning)
  else if (SemVer.Range.parse expr).isSome then .ok .null else .error (invalidRange expr)

def version (expr op actual : String) : Result := do
  let some range := SemVer.Range.parse expr | throw (invalidRange expr)
  let test : VersionTest := { expression := expr, op }
  let accepted ← (test.check range (.obj [("version",.str actual)])).mapError ArbQueryPlan.failure
  return .bool accepted

def plan : Json → Result
  | .arr [.str "attribute",.str op,.str v,.str raw] => testAttr op v raw
  | .arr [.str "validate",.str expr] => validate expr
  | .arr [.str "version",.str expr,.str op,.str value] => version expr op value
  | .arr [.str "path",.str pattern,.str path] => .ok (.bool (Glob.path pattern path))
  | _ => .error invalid

end Vnpm.Api.ArbQueryMatch
