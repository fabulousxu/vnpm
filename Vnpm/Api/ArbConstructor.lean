import Vnpm.Api.ArbDecision
import Vnpm.Api.TreeOptions

namespace Vnpm.Api.ArbConstructor
open ArbDecision

def incompatible := anyOf [["filtered","global"]]
def useDefault := anyOf [["absent"],["npmjs"]]
def invalidSave := anyOf [["specified","unknown"]]
def strategy : Tree String String :=
  .ask "global" (.leaf "shallow") (.ask "configured" (.leaf "setting") (.leaf "hoisted"))

/-- Explicit constructor choices are narrower than the versions accepted on disk. -/
def versions : List Decimal := [1,2,3]

def rules : Json := .obj [
  ("conflict",incompatible.encode id Json.bool), ("replace",useDefault.encode id Json.bool),
  ("save",invalidSave.encode id Json.bool), ("strategy",strategy.encode id Json.str),
  ("versions",.arr (versions.map Json.num)), ("registry",.str "registry.npmjs.org"),
  ("global",.str "Cannot operate on workspaces in global mode"),
  ("invalidVersion",.str "Invalid lockfileVersion config: "), ("invalidSave",.str "Invalid saveType "),
  ("cache",.str "/.npm/_cacache"), ("default",.str "hoisted"), ("globalStrategy",.str "shallow"),
  ("path",.str "."), ("prefix",.str "^"), ("timer",.str "arborist:ctor")]

def plan : Json → Result
  | .null => .ok rules
  | .str registry => Json.str <$> TreeOptions.registry (.str registry)
  | _ => .error invalid

end Vnpm.Api.ArbConstructor
