import Vnpm.Api.Protocol
import Vnpm.Config.Export

namespace Vnpm.Api.ConfigExport

open Config

def write (isDefault envSame cliOwn envOwn : Bool) : Bool :=
  if isDefault then !envSame else cliOwn || !envOwn

/-- Bits denote equality with the definition, equality with the environment
    layer and ownership in CLI and environment, in that order. -/
def choice (n : Nat) : Bool :=
  write (n.testBit 0) (n.testBit 1) (n.testBit 2) (n.testBit 3)

def key (name : String) : Json :=
  if Export.publicKey name then .str (Export.envName name) else .null

def plan : Json → Result
  | .arr raw => do
    let some names := raw.mapM Json.string? | throw invalid
    return .arr [.arr (names.map key),.arr ((List.range 16).map (Json.bool ∘ choice))]
  | _ => .error invalid

end Vnpm.Api.ConfigExport
