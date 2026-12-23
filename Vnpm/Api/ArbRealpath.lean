import Vnpm.Api.ArbDecision

namespace Vnpm.Api.ArbRealpath
open ArbDecision

def maximum : Nat := 2000

/-- Skip path resolution when out of depth and avoid observing the parent
    directory cache until the path itself has missed. -/
def step : Tree String String :=
  .ask "limit" (.leaf "loop")
    (.ask "known" (.leaf "cached")
      (.ask "base" (.ask "parent" (.leaf "child") (.leaf "ascend")) (.leaf "root")))

def entry : Tree String String :=
  .ask "missing" (.leaf "reject")
    (.ask "stat" (.leaf "reuse") (.leaf "load"))

def followLink : Tree String String :=
  .ask "same" (.leaf "loop") (.leaf "visit")

def rules : Json := .obj [
  ("maximum",.num maximum), ("step",step.encode id Json.str),
  ("entry",entry.encode id Json.str), ("follow",followLink.encode id Json.str),
  ("missing",.str "in realpathChild without parent being in realpath cache")]

/-- Preserve the original error's enumerable property order. The host
    appends the original path object after these fields. -/
def loop (path : String) : Json :=
  .arr [.str s!"ELOOP: too many symbolic links encountered, stat '{path}'",
        .obj [("errno",.num (-62)),("syscall",.str "stat"),("code",.str "ELOOP")]]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "loop",.str path] => .ok (loop path)
  | _ => .error invalid

end Vnpm.Api.ArbRealpath
