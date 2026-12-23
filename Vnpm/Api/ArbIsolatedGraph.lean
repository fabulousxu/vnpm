import Vnpm.Api.ArbDecision
import Vnpm.Install.Isolated.Graph

namespace Vnpm.Api.ArbIsolatedGraph
open ArbDecision Install.Isolated

def owners := anyOf [["root"],["workspace"]]
def omitEdge := anyOf [["dev","noDev"],["optional","noOptional"],["peer","noPeer"]]
def direct := anyOf [["ordinary"],["declared"]]
def file := anyOf [["link","file"]]
def location := anyOf [["workspace"],["child"],["file"]]
def missing := anyOf [["optional","unseen"]]
def legacy := anyOf [["found","other","active"]]
def metadata := anyOf [["found","other","active","external"]]
def rootDep := requireAll ["valid"] owners (.leaf false)
def traverse := anyOf [["present","unbundled","keep"]]

/-- Presence in the physical child set is checked independently for
    the node and the target, at the time each alternative is evaluated. -/
def discover : Tree String String :=
  alternatives [["local","outside","targetOutside"]] (.leaf "local")
    (requireAll ["dependency","ordinary","active","outside","targetOutside"]
      (.leaf "external") (.leaf "skip"))

def groups := hashGroups ["localDependencies"] ["externalDependencies"] ["externalOptionalDependencies"]

def rules : Json := .obj [
  ("declarations",.arr (declarationGroups.map fun (k,kind) => .arr [.str k,.str kind])),
  ("owners",owners.encode id Json.bool), ("omit",omitEdge.encode id Json.bool),
  ("direct",direct.encode id Json.bool), ("file",file.encode id Json.bool),
  ("location",location.encode id Json.bool), ("missing",missing.encode id Json.bool),
  ("legacy",legacy.encode id Json.bool), ("meta",metadata.encode id Json.bool),
  ("rootDep",rootDep.encode id Json.bool), ("traverse",traverse.encode id Json.bool),
  ("discover",discover.encode id Json.str), ("groups",.arr (groups.map Json.str))]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbIsolatedGraph
