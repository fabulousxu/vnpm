import Vnpm.Api.ArbReifyLink
import Vnpm.Api.ArbReifySparse

namespace Vnpm.Api.ArbReifyGlobal

/-- A global tree has one top per installed package, including a scoped
    package. Its top may not yet have a physical directory. -/
def topLevel (top : String) :=
  match top.dropPrefix? "node_modules/" with
  | some name => Package.Name.validOld name.copy
  | none => false

def member (top path : String) :=
  path == top || path.startsWith (top ++ "/node_modules/")

/-- Walk from the global library, never from an uncreated package.
    Keep the same component validation as the local sparse walk. -/
def sparse (top path : String) : Result :=
  if topLevel top && member top path && ArbReifyLink.slot path then
    ArbReifySparse.parts path
  else .error ArbReifyPath.outside

def plan : Json → Result
  | .arr [.str "sparse",.str top,.str path] => sparse top path
  | _ => .error invalid

end Vnpm.Api.ArbReifyGlobal
