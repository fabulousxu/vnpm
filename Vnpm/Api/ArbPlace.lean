import Vnpm.Api.ArbDecision
import Vnpm.Resolver.Place
import Vnpm.Config.Redact

namespace Vnpm.Api.ArbPlace
open ArbDecision

def fields := ["auditReport","dep","edge","explicitRequest","force","installLinks",
  "installStrategy","legacyPeerDeps","parent","preferDedupe","strictPeerDeps","updateNames"]

def current := anyOf [["resolved","valid","implicit","unchanged","accepted"]]
def skip := anyOf [["nested","declared","peer"]]
def stop := anyOf [["conflict"],["error"],["nested"],["shallow","parent","project"]]
def keep : Tree String Bool :=
  .ask "conflict" (anyOf [["self"]]) (anyOf [["full"]])
def warn := anyOf [["peer","invalid"]]
def cycle := anyOf [["same","nested"]]
def shadowed := anyOf [["valid","resolved","other"]]
def below := anyOf [["descendant","nested"]]
def pending := anyOf [["invalid","peer","clean","available","accepted"]]

def rules : Json := .obj [
  ("fields",.arr (fields.map Json.str)), ("current",current.encode id Json.bool),
  ("skip",skip.encode id Json.bool), ("stop",stop.encode id Json.bool),
  ("keep",keep.encode id Json.bool), ("warn",warn.encode id Json.bool),
  ("cycle",cycle.encode id Json.bool), ("shadowed",shadowed.encode id Json.bool),
  ("below",below.encode id Json.bool), ("pending",pending.encode id Json.bool)]

def plan : Json → Result
  | .null => .ok rules
  | .str spec => .ok (.str ("want: " ++ Config.redact spec))
  | _ => .error invalid

end Vnpm.Api.ArbPlace
