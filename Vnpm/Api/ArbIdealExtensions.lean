import Vnpm.Api.ArbDecision
import Vnpm.Resolver.ModuleRules

namespace Vnpm.Api.ArbIdealExtensions
open ArbDecision

def refresh := anyOf [["disk","changed"]]
def skip := anyOf [["project"],["workspace"],["top"],["module","link"]]
def affected := anyOf [["prior"],["matches"]]

inductive Layer where
  | npm | package
  deriving DecidableEq, Repr

def Layer.name : Layer → String
  | .npm => "npm"
  | .package => "package"

/-- The two passes must run in the same order for locked manifests
    and fresh manifests. The first pass can change the fields read by
    a selector and may detach nodes before the second inventory scan. -/
def layers : List Layer := [.npm,.package]

def rules : Json := .obj [
  ("layers",.arr (layers.map (Json.str ∘ Layer.name))),
  ("refresh",refresh.encode id Json.bool), ("skip",skip.encode id Json.bool),
  ("affected",affected.encode id Json.bool), ("memoize",.bool false)]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbIdealExtensions
