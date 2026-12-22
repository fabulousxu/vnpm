import Vnpm.Api.Protocol
import Vnpm.Package.Transform

namespace Vnpm.Api.ArbChanges
open Package Extensions

/-- Values are the host's isDeepStrictEqual comparisons for all names
    observed in the before and after maps. -/
def valid (data : Json) :=
  object data && data.fields.all fun p =>
    fields.contains p.1 && object p.2 && p.2.fields.all (fun q => q.2 matches .bool _)

def changed (comparisons : Json) :=
  Transform.differences (comparisons.fields.map Prod.fst) fun k => comparisons.get k == .bool true

def delta (data : Json) := Transform.summary fun field => changed (data.get field)

def provenance (data : Json) : Json :=
  if (delta data).isEmpty then .null
  else .obj (("extensionPoint",.str Transform.point) :: delta data)

def identity (resolved name version : String) :=
  Transform.identity (.obj [("_resolved",.str resolved),("name",.str name),("version",.str version)])

def plan : Json → Result
  | .arr [.str "identity",.str r,.str n,.str v] => .ok (.str (identity r n v))
  | .arr [.str "changes",data] =>
    if valid data then .ok (provenance data) else .error Api.invalid
  | _ => .error Api.invalid

end Vnpm.Api.ArbChanges
