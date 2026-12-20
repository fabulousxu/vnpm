import Vnpm.SemVer.RangeParse
import Vnpm.SemVer.Coerce
import Lean.Data.Json
import Vnpm.SemVer.Order
import Vnpm.SemVer.Increment

namespace Tests.SemVerProbe

open Vnpm.SemVer

def parseVersions (s : String) : Lean.Json :=
  Lean.toJson ([false, true].map fun loose =>
    let v := parse s loose
    [v.map Version.format, v.map Version.full, clean s loose])

def compareVersions (s : String) : Lean.Json := Id.run do
  let [a, b] := s.splitOn "\n" | return .null
  let some x := parse a | return .null
  let some y := parse b | return .null
  return Lean.toJson [sign (cmp x y), sign (cmpBuild x y)]

def increments (s : String) : Lean.Json := Id.run do
  let [input, command, id] := s.splitOn "\n" | return .null
  return Lean.toJson ([false, true].map fun loose =>
    [PreBase.zero, .one, .omitted].map fun base => inc input command loose id base)

def coercions (s : String) : Lean.Json :=
  Lean.toJson ([false, true].map fun loose => [false, true].map fun includePre =>
    (coerce s loose includePre).map Version.full)

private def inspectRange (text : String) (versions : List String) (loose includePre : Bool) :
    Lean.Json := Id.run do
  let some r := Range.parse text loose includePre | return .null
  return .arr #[Lean.toJson r.format, Lean.toJson (versions.map r.satisfies),
    Lean.toJson (r.select versions), Lean.toJson (r.select versions false)]

def ranges (input : String) : Lean.Json := Id.run do
  let text :: versions := input.splitOn "\x00" | return .null
  return Lean.toJson ([false, true].map fun loose =>
    [false, true].map fun includePre => inspectRange text versions loose includePre)

end Tests.SemVerProbe
