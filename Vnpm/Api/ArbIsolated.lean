import Vnpm.Api.ArbNodeFlags

namespace Vnpm.Api.ArbIsolated
open ArbDecision

/-- Every field descriptor specifies a fresh allocation or a scalar
    default. Insertion order is observable through Object.keys. -/
def initial : List (String × String) := [
  ("binPaths","list"), ("children","names"), ("edgesIn","set"), ("edgesOut","names"),
  ("fsChildren","set"), ("integrity","null"), ("inventory","map"),
  ("isInStore","false"), ("inBundle","false"), ("isRegistryDependency","false"),
  ("isRootDependency","false"), ("linksIn","set"), ("meta","metadata"), ("optional","false"),
  ("patched","null"), ("parent","null"), ("root","null"), ("tops","set"), ("workspaces","map")]

def direct := ["location","name","package","path"]
def flags := ["isInStore","inBundle","isOwnerWorkspace","isRegistryDependency","isRootDependency","optional"]
def options := ["parent","resolved","root"] ++ flags ++ ["patched"]

/-- Reference options are observed again on assignment. A flag is
    coerced to true immediately and never observed a second time. -/
def option (k : String) :=
  Tree.ask k (.leaf (if flags.contains k then "true" else "read")) (.leaf "keep")

def descriptor (key kind : String) := Json.arr [.str key,.str kind]
def entry (k : String) := Json.arr [.str k,(option k).encode id Json.str]

def rules : Json := .obj [
  ("initial",.arr (initial.map fun (k,t) => descriptor k t)),
  ("direct",.arr (direct.map Json.str)), ("options",.arr (options.map entry)),
  ("scripts",ArbNodeFlags.scripts.encode id Json.bool)]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbIsolated
