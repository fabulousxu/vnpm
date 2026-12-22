import Vnpm.Api.Protocol
import Vnpm.Package.Extensions

namespace Vnpm.Api.ArbSelectors

open Package.Extensions

/-- Some Arborist errors set their own enumerable name (the dependency).
    Preserve these fields separately from the generic API error envelope. -/
def report {α} (f : α → Json) : Except Issue α → Json
  | .error e => .arr [.bool false,.str e.cause.code,.str e.cause.message,.obj e.details]
  | .ok v => .arr [.bool true,f v]

def selector (part : String × Option String) : Json :=
  .obj [("name",.str part.1),("range",(part.2.map Json.str).getD .null)]

def descriptor (r : Rule) := (selector (r.name,r.range)).set "key" (.str r.key)

def ranges (range version : Json) : Bool :=
  match range,version with
  | .null,_ => true
  | .str spec,.str v => (Rule.mk "" "" (some spec) .null).accepts "" v
  | _,_ => false

def plan : Json → Result
  | .arr [.str "fields"] => .ok (.arr (fields.map Json.str))
  | .arr [.str "key",.str key] => .ok (report selector (readKey key))
  | .arr [.str "invalid",.str shown] =>
    let e : Issue := ⟨⟨"EEXTENSIONSELECTOR","Invalid packageExtensions selector: " ++ shown⟩,[]⟩
    .ok (report id (.error e))
  | .arr [.str "match",range,version] => .ok (.bool (ranges range version))
  | .arr [.str "rules",raw] => .ok (report (fun t => .arr (t.rules.map descriptor)) (readTable raw))
  | _ => .error invalid

end Vnpm.Api.ArbSelectors
