import Vnpm.Runtime.Registry
import Vnpm.Registry.Manifest

namespace Vnpm.Runtime.HttpClient

open CLI

def selectionFailure (cfg : Config.Layers) (e : Registry.Pick.Error) : Result :=
  if e.code == "ETARGET" then
    RegistryError.describe cfg e.code e.message
      "In most cases you or one of your dependencies are requesting a package version that doesn't exist." "notarget"
  else commandError cfg e.code e.message

/-- Fetch the registry identity after resolving any alias. Direct pacote
    callers forward before without applying Arborist's per-name exemptions. -/
def Client.manifest (cl : Client) (target : Package.Spec.Request) (full := false) :
    IO (Except PackageError Packument) := do
  let now ← DiskCache.clock
  let cfg := cl.cfg
  let response ← cl.packument target full
  return do
    let packet ← response
    let opts := Registry.ReleasePolicy.direct cfg now cl.platform.node
    let data ← (Registry.Manifest.select target packet.data opts).mapError fun e =>
      let err := selectionFailure cfg e
      {result := {err with stderr := packet.notice ++ err.stderr}, notice := packet.notice, message := e.message}
    return {packet with data}

end Vnpm.Runtime.HttpClient
