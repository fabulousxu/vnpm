import Vnpm.Api.ArbReportChoice
import Vnpm.Audit.Analysis

namespace Vnpm.Api.ArbReportGraph
open ArbDecision

/-- Every gate corresponds to one potentially effectful observation.
    Repeated names can carry different ranges and retain distinct reasons. -/
def expand := anyOf [["include","match","fresh"]]
def top := anyOf [["parent","new"]]
def track : Tree String String := .ask "normal" (.leaf "window") (.leaf "retain")
def close : Tree String String := .ask "empty" (.leaf "drop") (.leaf "trim")

def rules : Json := .obj [
  ("expand",expand.encode id Json.bool), ("top",top.encode id Json.bool),
  ("track",track.encode id Json.str), ("close",close.encode id Json.str),
  ("indirect",.str "metavuln"), ("index",.str "packageName")]

def key (name range : String) := name ++ "@" ++ range

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str name,.str range] => .ok (.str (key name range))
  | _ => .error invalid

end Vnpm.Api.ArbReportGraph
