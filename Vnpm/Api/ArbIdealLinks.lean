import Vnpm.Api.ArbDecision
import Vnpm.Resolver.Ideal

namespace Vnpm.Api.ArbIdealLinks
open ArbDecision

def skip := anyOf [["unplaced"],["external","nofollow"]]
def unseen := alternatives [["parent"],["fsParent"]]
  (.ask "fresh" (.leaf true) (.leaf false)) (.leaf false)
def queue := anyOf [["follow","orphan","detached"],["unseen"]]

def rules : Json := .obj [
  ("skip",skip.encode id Json.bool), ("unseen",unseen.encode id Json.bool),
  ("queue",queue.encode id Json.bool), ("tracker",.str "idealTree")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbIdealLinks
