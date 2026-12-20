import Lean.Data.Json
import Vnpm.SemVer.Order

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

end Tests.SemVerProbe
