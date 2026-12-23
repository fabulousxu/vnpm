import Vnpm.Api.ArbLockLoad
import Vnpm.Lockfile.Yarn

namespace Vnpm.Api.ArbLockEdge
open ArbDecision Lockfile

def active : Tree String Bool :=
  .ask "yarn" (.ask "valid" (.leaf true) (.leaf false)) (.leaf false)

def lookup : Tree String Bool :=
  let table := Tree.ask "entries" (.ask "size" (.leaf true) (.leaf false)) (.leaf false)
  .ask "resolved" (.ask "integrity" (.leaf false) table) table

def accepts : Tree String Bool :=
  .ask "entry" (.ask "version" (.leaf false)
    (.ask "integrity" (.leaf false)
      (.ask "resolved" (.leaf false) (.leaf true)))) (.leaf false)

def rewrite : Tree String Bool :=
  .ask "present" (.ask "default" (.ask "registry" (.leaf true) (.leaf false)) (.leaf false))
    (.leaf false)

def rules : Json := .obj [
  ("active",active.encode id Json.bool), ("lookup",lookup.encode id Json.bool),
  ("accepts",accepts.encode id Json.bool), ("rewrite",rewrite.encode id Json.bool)]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "file",.str address] => .ok (.bool (address.contains "file:"))
  | .arr [.str "default",.str address] =>
    .ok (.bool (Yarn.registryPath address "registry.yarnpkg.com").isSome)
  | .arr [.str "normalize",.str address] => .ok (.str (Yarn.normalize address))
  | _ => .error invalid

end Vnpm.Api.ArbLockEdge
