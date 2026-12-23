import Vnpm.Api.ArbReifyGlobal
import Vnpm.Api.ArbReifyContents
import Vnpm.Api.ArbNodeBins

namespace Vnpm.Api.ArbGlobalBin

/-- Only the direct Unix command and sectioned manual-page layouts can
    be registered outside the library. Paths are relative to the prefix. -/
def file : List String → Bool
  | ["bin", name] => ArbReifyContents.bin name && ArbNodeBins.permitted name &&
      ArbNodeBins.key name == name
  | ["share","man",folder,name] => ArbReifyContents.bin name &&
      ArbNodeBins.page (.str name) == some (folder,name)
  | _ => false

def owner (top : String) :=
  ArbReifyGlobal.topLevel top && ArbReifyLink.slot top

def register (top path : String) := owner top && file (path.splitOn "/")

/-- The host resolves the current link's text against its original parent,
    then supplies a path relative to the global library. -/
def target (top path : String) :=
  owner top && Install.BinLinks.safe path && path.startsWith (top ++ "/")

def require (accepted : Bool) : Result :=
  if accepted then .ok .null else .error ArbReifyPath.outside

def plan : Json → Result
  | .arr [.str "register",.str top,.str path] => require (register top path)
  | .arr [.str "target",.str top,.str path] => require (target top path)
  | _ => .error invalid

end Vnpm.Api.ArbGlobalBin
