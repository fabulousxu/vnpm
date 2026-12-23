import Vnpm.Api.ArbDecision
import Vnpm.Package.Platform

namespace Vnpm.Api.ArbInstallChecks
open Package

def rules : Json := .obj [
  ("engine",.str "Unsupported engine"), ("engineCode",.str "EBADENGINE"),
  ("platform",.str "Unsupported platform"), ("platformCode",.str "EBADPLATFORM")]

/-- Falsy versions suppress an individual engine check. A truthy non-string
    value is represented by true and cannot match a version range. -/
def version (v range : Json) : Bool :=
  if !Update.truthy v || !Update.truthy range then true else
    v.string?.any (fun text => Platform.engine text range)

def engines (node npm nodeRange npmRange : Json) (force : Bool) : Bool :=
  (force || version node nodeRange) && version npm npmRange

/-- When a host supplied a non-string version, the range constructor runs
    first. A wildcard has no comparator and reads the prerelease list. -/
def foreignVersion (range : Json) : String :=
  match range.string?.bind (fun text => SemVer.Range.parse text false true) with
  | none => "unsupported"
  | some parsed => if parsed.alternatives.contains [] then "prerelease" else "type"

def atom : Json → Bool
  | .null | .str _ | .bool true => true
  | _ => false

/-- Null is an unknown current platform. It can never equal a string
    entry, even an empty string. An ill-typed entry after a matching
    negation isn't observed by npm. -/
def check (current : Option String) (items : List Json) : Json :=
  let head := items.takeWhile (·.string?.isSome)
  let keys := head.filterMap Json.string?
  if current.any (fun v => keys.contains ("!" ++ v)) then .bool false
  else if head.length != items.length then .null
  else .bool (match current with
    | none => keys == ["any"] || keys.all (·.startsWith "!")
    | some v => Platform.checkList v keys)

def family (contents : String) : Json :=
  if contents.contains "musl" then .str "musl" else
  if contents.contains "GNU C Library" then .str "glibc" else .null

def report (glibc : Bool) (paths : List String) : Json :=
  if glibc then .str "glibc" else
  if paths.any (fun p => p.contains "libc.musl-" || p.contains "ld-musl-") then .str "musl"
  else .null

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "foreign",r] => if atom r then .ok (.str (foreignVersion r)) else .error invalid
  | .arr [.str "engines",n,m,r,s,.bool force] => do
    if ![n,m,r,s].all atom then throw invalid
    return .bool (engines n m r s force)
  | .arr [.str "check",.str key,.arr items] => .ok (check (some key) items)
  | .arr [.str "check",.null,.arr items] => .ok (check none items)
  | .arr [.str "family",.str data] => .ok (family data)
  | .arr [.str "report",.bool g,.arr items] => do
    let some paths := items.mapM Json.string? | throw invalid
    return report g paths
  | _ => .error invalid

end Vnpm.Api.ArbInstallChecks
