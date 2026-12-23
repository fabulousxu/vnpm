import Vnpm.Api.ArbLockCommit
import Vnpm.Api.Document

namespace Vnpm.Api.ArbLockSave
open ArbDecision

def warn : Tree String Bool :=
  .ask "hidden" (.leaf false) (.ask "original" (.ask "different" (.leaf true) (.leaf false)) (.leaf false))

def yarn : Tree String String :=
  .ask "present" (.ask "nonempty" (.leaf "write") (.leaf "size")) (.leaf "value")

def missing : Tree String Bool :=
  .ask "hidden" (.ask "absent" (.leaf true) (.leaf false)) (.leaf false)

def rules : Json := .obj [
  ("warn",warn.encode id Json.bool), ("yarn",yarn.encode id Json.str),
  ("missing",missing.encode id Json.bool), ("unloaded",.str "run load() before saving data")]

def target (entry : Document.Target) : Result := do
  let action ← Document.guardTarget entry false false false
  return .bool (action == .create)

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "target",.null] => target .absent
  | .arr [.str "target",.arr [.bool regular,.bool single]] => target (.present regular single)
  | .arr [.str "directory",.bool true] => .ok .null
  | .arr [.str "directory",.bool false] => .error Document.unsafeFile
  | _ => .error invalid

end Vnpm.Api.ArbLockSave
