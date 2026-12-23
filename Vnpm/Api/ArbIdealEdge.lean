import Vnpm.Api.ArbDecision
import Vnpm.Resolver.Candidate

namespace Vnpm.Api.ArbIdealEdge
open ArbDecision

def cached := anyOf [["reuse","known"]]
def retry := anyOf [["advisory","invalid"]]
def refine := anyOf [["second","valid"]]
def required := anyOf [["primary","regular"],["advisory","secondary","nonOptional"]]
def skip := anyOf [["global","project"]]
def available := anyOf [["found","valid"]]
def accept := anyOf [["present","satisfies"]]

def rules : Json := .obj [
  ("cached",cached.encode id Json.bool), ("retry",retry.encode id Json.bool),
  ("refine",refine.encode id Json.bool), ("required",required.encode id Json.bool),
  ("skip",skip.encode id Json.bool), ("available",available.encode id Json.bool),
  ("accept",accept.encode id Json.bool)]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbIdealEdge
