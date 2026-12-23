import Vnpm.Api.ArbDecision
import Vnpm.Api.ArbFlags
import Vnpm.Resolver.Requirements

namespace Vnpm.Api.ArbNodeFlags
open ArbDecision

def omitChecks := [["peer","hasPeer"],["dev","hasDev"],["optional","hasOptional"],
  ["devOptional","hasOptional","hasDev"]]

def shouldSkip : Tree String Bool :=
  .ask "nonempty" (alternatives [["project"],["workspace"]] (anyOf omitChecks) (.leaf false))
    (.leaf false)

def scripts := anyOf [["declared"],["install"],["preinstall"],["postinstall"]]

def projectRoot := anyOf [["root"],["target"]]

def workspace : Tree String String :=
  .ask "project" (.leaf "no") (.ask "edge"
    (.ask "to" (alternatives [["target"],["self"]] (.leaf "yes") (.leaf "no"))
      (.leaf "absent")) (.leaf "no"))

def reset (v : Bool) : Json :=
  .arr (ArbFlags.edgeOrder.map fun bit => .arr [.str bit.name,.bool v])

def rules : Json := .obj [
  ("omit",shouldSkip.encode id Json.bool), ("scripts",scripts.encode id Json.bool),
  ("project",projectRoot.encode id Json.bool), ("workspace",workspace.encode id Json.str),
  ("on",reset true), ("off",reset false)]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbNodeFlags
