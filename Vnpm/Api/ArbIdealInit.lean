import Vnpm.Api.ArbDecision

namespace Vnpm.Api.ArbIdealInit
open ArbDecision

def source : Tree String String :=
  .ask "global" (.leaf "global") (alternatives [["disabled"],["all"]] (.leaf "reset") (.leaf "virtual"))

/-- Global updates need the actual tree only for individual names.
    A reset can still discover a file, so use the observed metadata. -/
def actual := anyOf [["partial","local","absent"],["global","named"]]
def rootKind : Tree String String := .ask "same" (.leaf "node") (.leaf "link")
def fatal := anyOf [["json"],["internal"]]
def version : Tree String String := .ask "configured" (.leaf "configured") (.leaf "default")

def rules : Json := .obj [
  ("source",source.encode id Json.str), ("actual",actual.encode id Json.bool),
  ("rootKind",rootKind.encode id Json.str), ("fatal",fatal.encode id Json.bool),
  ("version",version.encode id Json.str), ("timer",.str "idealTree:init")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbIdealInit
