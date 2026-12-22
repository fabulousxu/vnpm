import Vnpm.Api.ArbSelectors

namespace Vnpm.Api.ArbMatch
open Package.Extensions

def row (item : Json × Nat) : Except Error Rule :=
  let index := Json.str (toString item.2)
  match item.1 with
  | .arr [.str key,.str name,.null] => .ok ⟨key,name,none,index⟩
  | .arr [.str key,.str name,.str range] => .ok ⟨key,name,some range,index⟩
  | _ => .error invalid

def conflict (table : Table) (name version : String) : Json.Fields :=
  [("name",.str name), ("version",.str version),
   ("selectors",.arr ((table.hits name version).map fun r => .str r.key))]

/-- Rule.ext is the array index for this request. Reusing Table.select
    avoids confusing two rules whose public keys were edited to coincide. -/
def choose (table : Table) (name version : String) : Except Issue (Option Rule) :=
  (table.select name version).mapError fun e => ⟨e, conflict table name version⟩

def resolve (table : Table) (name version : String) (probe : Bool) : Json :=
  if probe then .bool (table.wouldMatch name version) else
    ArbSelectors.report (fun result => (result.map Rule.ext).getD .null) (choose table name version)

def plan : Json → Result
  | .arr [.bool probe,.arr rows,.str name,.str version] => do
    let rules ← rows.zipIdx.mapM row
    return resolve {rules} name version probe
  | _ => .error invalid

end Vnpm.Api.ArbMatch
