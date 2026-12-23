import Vnpm.Api.ArbLockMeta
import Vnpm.Lockfile.Hidden

namespace Vnpm.Api.ArbHiddenLock
open Lockfile.Hidden

def visit (loc : String) (lock modified : Int) (present : Bool) : Json :=
  let names : Std.HashSet String := if present then {loc} else {}
  let problem := (Fact.directory loc modified).problem lock names
  .arr [.bool (container loc),(problem.map fun e => Json.str e.message).getD .null]

def extras (rows : Json.Fields) : Json :=
  let out := extra (.obj rows)
  .arr [ArbLockMeta.strings out.marked,ArbLockMeta.strings out.dirs]

def finish (observed locations : List String) : Json :=
  match missing (observed.map Fact.seen) locations with
  | none => .null
  | some loc => .str ("missing from node_modules: " ++ loc)

def plan : Json → Result
  | .arr [.str "visit",.str loc,.num lock,.num mtime,.bool present] => do
    let some start := lock.render.toInt? | throw invalid
    let some changed := mtime.render.toInt? | throw invalid
    return visit loc start changed present
  | .arr [.str "extra",.obj rows] => .ok (extras rows)
  | .arr [.str "finish",.arr seen,.arr locs] => do
    let some observed := seen.mapM Json.string? | throw invalid
    let some names := locs.mapM Json.string? | throw invalid
    return finish observed names
  | _ => .error invalid

end Vnpm.Api.ArbHiddenLock
