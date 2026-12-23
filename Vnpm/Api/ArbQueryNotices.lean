import Vnpm.Api.ArbDecision
import Vnpm.Graph.Query.Vulnerable

namespace Vnpm.Api.ArbQueryNotices
open ArbDecision Graph.Query

def submit := anyOf [["dependency","public","new"]]
def rules : Json := .obj [
  ("endpoint",.str Audit.Bulk.endpoint), ("method",.str "POST"), ("gzip",.bool true),
  ("send",submit.encode id Json.bool)]

def levels (ks : List String) : Json :=
  if ks.isEmpty || ks.contains "*" then .null else .arr (ks.map Json.str)

def categories (ks : List String) : Json :=
  if ks.contains "*" then .str "length" else .arr (ks.map (fun k => .str ("CWE-" ++ k)))

def clause (a b : List String) := Json.arr [levels a, categories b]

def compile : Json → Except Error Json
  | .arr [.arr first,.arr second] => do
    let some a := first.mapM Json.string? | throw invalid
    let some b := second.mapM Json.string? | throw invalid
    return clause a b
  | _ => .error invalid

def malformed (message : String) : Error := {name := "TypeError",message}

def interval (kind raw : String) : Except Error SemVer.Range :=
  match kind with
  | "undefined" | "null" => .error (malformed (Vulnerable.readError kind "trim").message)
  | "string" => (Vulnerable.parseRange raw).mapError fun e => malformed e.message
  | _ => .error (malformed "range.trim is not a function")

def applies (kind raw versionType version : String) : Result := do
  let condition ← interval kind raw
  let current ← interval versionType version
  return .bool (condition.intersects current)

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "compile",.arr clauses] => do return .arr (← clauses.mapM compile)
  | .arr [.str "applies",.str kind,.str raw,.str k,.str v] => applies kind raw k v
  | _ => .error invalid

end Vnpm.Api.ArbQueryNotices
