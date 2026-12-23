import Vnpm.Api.ArbDecision
import Vnpm.Api.ArbFlags
import Vnpm.Graph.Virtual

namespace Vnpm.Api.ArbVirtual
open ArbDecision

def reuse := anyOf [["root","meta"]]
def mixed := anyOf [["devOptional"],["dev"],["optional"]]
def exclude := anyOf [["root"],["link","toRoot"]]
def bundle := anyOf [["bundled","parentOutside","declared"]]
def reset := anyOf [["nonRoot","different"]]

def copyOrder : List ArbFlags.Bit := [.extraneous,.devOptional,.peer,.optional,.dev]

def rules : Json := .obj [
  ("reuse",reuse.encode id Json.bool), ("mixed",mixed.encode id Json.bool),
  ("exclude",exclude.encode id Json.bool), ("bundle",bundle.encode id Json.bool),
  ("reset",reset.encode id Json.bool),("copy",.arr (copyOrder.map fun b => .str b.name))]

def issue (e : Lockfile.Error) : Error := {message := e.message, code := e.code}

/-- Only the caller supplying its own root may proceed without a lock.
    An existing root.meta takes the separate reuse path. -/
def requireLock (onDisk supplied : Bool) : Result :=
  if onDisk || supplied then .ok .null else
    .error {code := "ENOLOCK", message := "loadVirtual requires existing package-lock.json file"}

def target (location dest : String) (present : Bool) : Result :=
  if present then .ok .null else .error (issue (Graph.Virtual.missing location dest))

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "open",.bool onDisk,.bool supplied] => requireLock onDisk supplied
  | .arr [.str "link",.str loc,.str dest,.bool present] => target loc dest present
  | _ => .error invalid

end Vnpm.Api.ArbVirtual
