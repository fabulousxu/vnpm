import Vnpm.Api.ArbDecision
import Vnpm.Lifecycle.Build

namespace Vnpm.Api.ArbRebuildScript
open ArbDecision Lifecycle

def skip := anyOf [["removed"],["link","stored"]]
def stdio : Tree String String := .ask "foreground" (.leaf "inherit") (.leaf "pipe")

/-- One slot for foreground scripts. A null request leaves parallelism
    to the shared Arborist task scheduler on this host. -/
def workers : Tree String Json := .ask "foreground" (.leaf (.num 1)) (.leaf .null)

def rules : Json := .obj [
  ("skip",skip.encode id Json.bool), ("stdio",stdio.encode id Json.str),
  ("workers",workers.encode id id), ("timer",.str "build:run:")]

def flags (f : Graph.Flags) : Json :=
  .obj ((Build.scriptFlags f).map (fun (k,v) => (k,Json.str v)))

def plan : Json → Result
  | .null => .ok rules
  | .arr [.bool optional,.bool dev,.bool peer,.bool devOptional] =>
    .ok (flags {optional,dev,peer,devOptional})
  | _ => .error invalid

end Vnpm.Api.ArbRebuildScript
