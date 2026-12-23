import Vnpm.Api.ArbNodeBins

namespace Vnpm.Api.ArbBinCheck
open ArbDecision

def required := anyOf [["top","normal"]]
def owned := anyOf [["same"],["under"]]

/-- Package paths are rooted for normalization only. Keep a trailing
    slash on a nonempty result and preserve colons in the file name. -/
def target (value : String) : String :=
  let path := value.replace "\\" "/"
  let parts := Config.Path.components path
  if parts.isEmpty then ""
  else String.intercalate "/" parts ++ if path.endsWith "/" then "/" else ""

def item (pair : String × String) : Option (String × Json) := do
  let key := ArbNodeBins.key pair.1
  let path := target pair.2
  guard (key != "" && key != "." && key != ".." && !path.isEmpty)
  return (key,.str path)

/-- A JS object can remain empty when none of the assignments create
    an own property. Distinguish this case from deleting the field. -/
def clean (pairs : List (String × String)) : Json :=
  let items := pairs.filterMap item
  if items.isEmpty then .null else
    Json.object (items.filter (fun v => v.1 != "__proto__"))

def rules : Json := .obj [
  ("required",required.encode id Json.bool), ("owned",owned.encode id Json.bool),
  ("global",.str (ArbNodeBins.folder true false)), ("local",.str (ArbNodeBins.folder false false)),
  ("exists",.str "EEXIST"), ("message",.str "EEXIST: file already exists")]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "clean",.arr raw] => do
    let some pairs := raw.mapM ArbNodeBins.parseEntry | throw invalid
    return clean pairs
  | _ => .error invalid

end Vnpm.Api.ArbBinCheck
