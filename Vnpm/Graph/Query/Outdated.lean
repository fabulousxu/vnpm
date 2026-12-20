import Vnpm.Graph.Tree
import Vnpm.Registry.ReleasePolicy

namespace Vnpm.Graph.Query.Updates

open Package.Update SemVer

structure Release where
  raw : String
  version : Version
  deriving Repr, BEq

def eligible (times : Json) (before : Option Int) (key : String) : Bool := Id.run do
  let some cutoff := before | return true
  if !truthy times then return true
  return (Registry.ReleaseTime.millis (times.text key)).any (· ≤ cutoff)

def releases (doc : Json) (before : Option Int) : Except Error (List Release) := do
  if doc.get "versions" == .null then throw ⟨"", "Cannot convert undefined or null to object"⟩
  let versions ← (entries (doc.get "versions")).mapM fun (raw, _) => do
    let some version := SemVer.parse raw | throw ⟨"", "Invalid Version: " ++ raw⟩
    return {raw, version : Release}
  let sorted := versions.mergeSort fun a b => cmp a.version b.version != .gt
  return sorted.filter fun v => eligible (doc.get "time") before v.raw

def newer (current : Version) (all : List Release) :=
  all.filter fun r => cmp r.version current == .gt

/-- Only stable major, minor and patch transitions can match these three
    selectors. npm semver treats promotion of 1.0.0-beta as a major change. -/
def change (low high : Version) : String := Id.run do
  if !high.pre.isEmpty then return ""
  if !low.pre.isEmpty then
    if low.patch == 0 && low.minor == 0 then return "major"
    if (low.major, low.minor, low.patch) == (high.major, high.minor, high.patch) then
      return if low.patch == 0 then "minor" else "patch"
  if low.major != high.major then return "major"
  if low.minor != high.minor then return "minor"
  if low.patch != high.patch then return "patch"
  return ""

def matching (spec : String) (inside : Bool) (rs : List Release) : List Release :=
  let range := SemVer.Range.parse spec
  rs.filter fun r => range.any (·.test r.version) == inside

def names (rs : List Release) : Json := .arr (rs.map (Json.str ·.raw))

def edgeInfo (edges : List Edge) (inside : Bool) (rs : List Release) : List Json :=
  edges.filterMap fun edge => do
    let found := matching edge.spec inside rs
    guard (!found.isEmpty)
    return .obj [("from", .str edge.src), ("versions", names found)]

def inspect (n : Node) (edges : List Edge) (kind : String) (rs : List Release) (previous : Json) :
    Except Error (Bool × Json) := do
  let data := previous.set "versions" (names rs)
  if rs.isEmpty then return (false, data)
  let some current := SemVer.parse n.version | throw ⟨"", "Invalid Version: " ++ n.version⟩
  let greater := newer current rs
  if greater.isEmpty then return (false, data)
  match kind with
  | "any" => return (true, data)
  | "major" | "minor" | "patch" =>
    return (greater.any (fun r => change current r.version == kind), data)
  | "in-range" | "out-of-range" =>
    let inside := kind == "in-range"
    let hits := edgeInfo edges inside greater
    if hits.isEmpty then return (false, data)
    let tag := if inside then "inRange" else "outOfRange"
    let info := (data.get "outdated").set tag (.arr hits)
    return (true, data.set "outdated" info)
  | _ => return (false, data)

end Vnpm.Graph.Query.Updates
