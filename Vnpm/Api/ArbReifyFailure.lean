import Vnpm.Api.ArbDecision
import Vnpm.Install.Retention
import Vnpm.Runtime.Retirement

namespace Vnpm.Api.ArbReifyFailure
open ArbDecision

def rejection := anyOf [["string","patch"]]
def observe : Tree String Bool := .ask "optional" (.leaf true) (.leaf false)

def instruction (retire : Bool) : Json := .obj [
  ("move",.bool retire), ("label",.str (Runtime.Retirement.verb retire))]

def rules : Json := .obj [
  ("observe",observe.encode id Json.bool), ("rejection",rejection.encode id Json.bool),
  ("patch",.str Install.Retention.patchPrefix),
  ("failure",.str "failed optional dependency"), ("mark",.str "mark"),
  ("delete",instruction false), ("retire",instruction true)]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbReifyFailure
