import Vnpm.Api.ArbDecision
import Vnpm.Registry.SourcePolicy

namespace Vnpm.Api.ArbIdealManifest
open ArbDecision Registry.SourcePolicy

def sources : List (String × String) :=
  [("git","allowGit"),("remote","allowRemote"),("file","allowFile"),("directory","allowDirectory")]

def owner := anyOf [["project"],["workspace"]]
def reuse : Tree String String := .ask "known" (.leaf "reuse") (.leaf "load")

def rules : Json := .obj [
  ("sources",.arr (sources.map fun (kind,key) => .arr [.str kind,.str key])),
  ("owner",owner.encode id Json.bool), ("reuse",reuse.encode id Json.str)]

def policy (kind value : String) (root : Bool) : Result :=
  if !(sources.any (·.1 == kind)) then .error invalid
  else if allowed value root then .ok .null
  else .ok (.arr [.str ("EALLOW" ++ kind.toUpper),.str (message kind value)])

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "policy",.str kind,.str value,.bool root] => policy kind value root
  | .arr [.str "display",.str raw] => .ok (.str (Config.redact raw))
  | _ => .error invalid

end Vnpm.Api.ArbIdealManifest
