import Vnpm.Data.Json
import Std.Data.HashSet

namespace Vnpm.Package.DependencyGroups

def keys (fields : Json.Fields) : Std.HashSet String :=
  .ofList (fields.map Prod.fst)

/-- Only production declarations shadowed by optional entries are
    removed. Preserve the order established by the locale comparator. -/
def withoutOptional (optional sorted : Json.Fields) : Json.Fields :=
  if optional.isEmpty || sorted.isEmpty then sorted else
  let skip := keys optional
  sorted.filter (fun p => !skip.contains p.1)

/-- Iterate the original peer list, looking up the updated spec in the
    new peer group. A removed peer cannot resurrect a dependency. -/
def peerWrites (prod peers fresh : Json.Fields) : Json.Fields :=
  if prod.isEmpty || peers.isEmpty || fresh.isEmpty then [] else
  let old := keys prod
  let values := (Json.objectIndex fresh).values
  peers.filterMap fun (k,_) =>
    if old.contains k then values[k]?.map (k,·) else none

def group (result : Json.Fields) (key : String) : Json.Fields :=
  ((result.lookup key).getD .null).fields

/-- Appending all changes to the input of Json.object updates existing
    values at their first position and adds new keys in peer order.
    Integer keys are enumerated numerically as in the other groups. -/
def restore (prod peers result : Json.Fields) : Json.Fields :=
  let updates := peerWrites prod peers (group result "peerDependencies")
  if updates.isEmpty then result else
  let current := group result "dependencies"
  Json.put "dependencies" (Json.object (current ++ updates)) result

end Vnpm.Package.DependencyGroups
