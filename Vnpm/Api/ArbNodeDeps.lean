import Vnpm.Api.ArbDecision
import Vnpm.Graph.Dependency

namespace Vnpm.Api.ArbNodeDeps
open ArbDecision Graph

def valid := anyOf [["present","object"]]
def peers := anyOf [["present","object","modern"]]
def peerKind : Tree String String :=
  .ask "optional" (.leaf Kind.peerOptional.label) (.leaf Kind.peer.label)
def register := anyOf [["absent"],["ordinary"]]
def src := anyOf [["original"],["sourceTop","sourceLocal","sourcePath"]]
def dev := requireAll ["top","local","path","outside"] src (.leaf false)
def ordinary : List (String × Kind) :=
  [("dependencies",.prod),("optionalDependencies",.optional)]
def field (p : String × Kind) : Json := .arr [.str p.1,.str p.2.label]

def rules : Json := .obj [
  ("valid",valid.encode id Json.bool), ("peers",peers.encode id Json.bool),
  ("register",register.encode id Json.bool), ("peerKind",peerKind.encode id Json.str),
  ("peerOrder",.arr [.str Kind.peer.label,.str Kind.peerOptional.label]),
  ("ordinary",.arr (ordinary.map field)), ("dev",dev.encode id Json.bool),
  ("development",field ("devDependencies",.dev)),
  ("workspace",.str Kind.workspace.label), ("prefix",.str "file:"),
  ("invalidPackage",.str "setting Node.package to non-object")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbNodeDeps
