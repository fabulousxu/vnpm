import Vnpm.Api.Protocol
import Vnpm.Install.RegistrySource

namespace Vnpm.Api.ArbIdentity
open Install.RegistrySource

def field (bundled conditional valid : Bool) : String :=
  if useRaw bundled conditional valid then "rawSpec" else "spec"

def decodeClaim : Json → Except Error Claim
  | .arr [.str name,.bool root,.bool peer,.bool alias] =>
    if name.isEmpty then .error invalid else .ok (makeClaim name root peer alias)
  | _ => .error invalid

def selectedNames (claims : List Claim) : Json :=
  match names claims with
  | [] => .null
  | head :: tail => .arr ((head :: tail).map Json.str)

def plan : Json → Result
  | .arr [.str "field",.bool bundled,.bool conditional,.bool valid] =>
    .ok (.str (field bundled conditional valid))
  | .arr [.str "peer",.bool peer,.bool alias] => .ok (.bool (ordinaryPeer peer alias))
  | .arr [.str "names",.arr edges] => do
    let claims ← edges.mapM decodeClaim
    return selectedNames claims
  | _ => .error invalid

end Vnpm.Api.ArbIdentity
