import Vnpm.Api.ArbReportItem
import Vnpm.Audit.Advisory

namespace Vnpm.Api.ArbReportRange
open Audit

def source (name range : String) (safe : List String) (changed : Bool) : Exposure × Bool :=
  (⟨name,Ranges.parse range,safe.filterMap (SemVer.parse · true)⟩,changed)

def available (a : Advisory) := a.versions.filter (!a.test ·)

def encode (a : Advisory) : Json := .arr [
  .str a.name,.str a.range,.arr ((available a).map Json.str),.bool a.updated]

def decode : Json → Except Error (Option (Exposure × Bool))
  | .null => .ok none
  | .arr [.str name,.str range,.arr safe,.bool changed] => do
    let some xs := safe.mapM Json.string? | throw invalid
    return some (source name range xs changed)
  | _ => .error invalid

def packet (a : Advisory) : Json :=
  let observed := a.marks.observed.toList.map fun (v,b) => Json.arr [.str v,.bool b]
  .arr [a.json,encode a,.arr observed]

def failure (e : Advisory.CalculationError) : Error :=
  { message := e.message, name := if e.message.startsWith "loading" then "Error" else "TypeError"
    details := [("updated",.bool e.updated)] }

def calculate (name id : String) (input pack cached child : Json) : Result := do
  let context ← decode child
  let a ← (Advisory.compute name id input pack context cached).mapError failure
  return packet a

def check (child : Option (Exposure × Bool)) (range v : String) (row : Json) (spec : Option String) :=
  match child with
  | none => Ranges.matchesVersion (Ranges.parse range) v
  | some (x,_) =>
    let k := Exposure.request x.name row spec
    x.applies k.1 k.2

def plan : Json → Result
  | .null => .ok (.obj [("direct",.str "advisory"),("indirect",.str "metavuln")])
  | .arr [.str "load",.str name,.str id,.obj input,.obj pack,.obj cached,child] =>
    calculate name id (.obj input) (.obj pack) (.obj cached) child
  | .arr [.str "test",child,.str range,.str v,row,spec] => do
    if spec != .null && spec.string?.isNone then throw invalid
    return .bool (check (← decode child) range v row spec.string?)
  | .arr [.str "matches",.str range,.str v] =>
    .ok (.bool (Ranges.matchesVersion (Ranges.parse range) v))
  | _ => .error invalid

end Vnpm.Api.ArbReportRange
