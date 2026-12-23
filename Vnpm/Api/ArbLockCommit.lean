import Vnpm.Api.ArbLockLoad

namespace Vnpm.Api.ArbLockCommit
open ArbDecision Lockfile

def dependency (loc : String) : Bool :=
  loc == "node_modules" || loc.startsWith "node_modules/" || loc.contains "/node_modules/"

def includeNode : Tree String Bool :=
  .ask "tree" (.leaf false)
    (.ask "root" (.leaf false) (.ask "empty" (.leaf false) (.leaf true)))

def stale : Tree String Bool :=
  .ask "extra" (.ask "dependency" (.leaf false)
    (.ask "parent" (.ask "parentRoot" (.leaf true) (.leaf false)) (.leaf true))) (.leaf false)

def inert : Tree String Bool :=
  .ask "inert" (.ask "version" (.leaf false) (.leaf true)) (.leaf false)

def projectFields : Tree String String :=
  .ask "modern" (.leaf "dependencies") (.ask "legacy" (.leaf "packages") (.leaf ""))

def finalize : Tree String String :=
  .ask "hidden" (.leaf "hidden")
    (.ask "tree" (.ask "throughThree" (.leaf "write") (.leaf "none")) (.leaf "none"))

def upgrade (feature : String) : Tree String Bool :=
  .ask "hidden" (.leaf false)
    (.ask feature (.ask "old" (.leaf true) (.leaf false)) (.leaf false))

def rules : Json := .obj [
  ("include",includeNode.encode id Json.bool), ("stale",stale.encode id Json.bool),
  ("inert",inert.encode id Json.bool), ("project",projectFields.encode id Json.str),
  ("finalize",finalize.encode id Json.str), ("upgradeVersion",.num 4),
  ("patch",(upgrade "patched").encode id Json.bool),
  ("extension",(upgrade "extended").encode id Json.bool),
  ("hashes",ArbLockMeta.strings ["packageExtensionsHash","npmExtensionHash"])]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "dependency",.str loc] => .ok (.bool (dependency loc))
  | .arr [.str "upgrade",.bool hasPatch,.str current] => .ok (.str (upgradeMessage hasPatch current))
  | .arr [.str "conversion",.str path,.str previous,.str next] =>
    .ok (.str (conversionMessage path previous next))
  | _ => .error invalid

end Vnpm.Api.ArbLockCommit
