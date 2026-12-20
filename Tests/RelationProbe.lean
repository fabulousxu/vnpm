import Vnpm.SemVer.Relations
import Lean.Data.Json

namespace Tests.RelationProbe

open Vnpm.SemVer

def relations (input : String) : Lean.Json := Id.run do
  let [a, b] := input.splitOn "\n" | return .null
  return Lean.toJson ([false, true].map fun pre => Id.run do
    let some x := Range.parse a false pre | return Lean.Json.null
    let some y := Range.parse b false pre | return Lean.Json.null
    let version := parse a
    return Lean.Json.arr #[Lean.toJson (x.intersects y), Lean.toJson (a == b || x.subset y),
      Lean.toJson (version.map (y.outside · true)), Lean.toJson (version.map (y.outside · false))])

end Tests.RelationProbe
