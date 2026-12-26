import Vnpm.Runtime.Registry
import Vnpm.Registry.Manifest

namespace Vnpm.Runtime.HttpClient

open CLI

def localCutoff (opts : Registry.Pick.Options) : IO Registry.Pick.Options := do
  let some ms := opts.before | return opts
  let .ok rules ← Std.Time.Database.defaultGetLocalZoneRules.toBaseIO | return opts
  let time := Std.Time.Timestamp.ofMillisecondsSinceUnixEpoch (.ofInt ms)
  let localTime := Std.Time.DateTime.ofTimestamp time rules
  return {opts with beforeDisplay := some (Registry.ReleaseTime.format localTime)}

def selectionFailure (cfg : Config.Layers) (e : Registry.Pick.Error) : Result :=
  if e.code == "ETARGET" then
    RegistryError.describe cfg e.code e.message
      "In most cases you or one of your dependencies are requesting a package version that doesn't exist." "notarget"
  else commandError cfg e.code e.message

private def Client.selectResponse (cl : Client) (target : Package.Spec.Request)
    (now : Int) (response : Except PackageError Packument) :
    IO (Except PackageError Packument) := do
  let cfg := cl.cfg
  let opts ← localCutoff (Registry.ReleasePolicy.direct cfg now cl.platform.node)
  return do
    let packet ← response
    let data ← (Registry.Manifest.select target packet.data opts).mapError fun e =>
      let err := selectionFailure cfg e
      {code := e.code, result := {err with stderr := packet.notice ++ err.stderr}, notice := packet.notice,
       message := e.message}
    return {packet with data}

/-- Fetch the registry identity after resolving any alias. Direct pacote
    callers forward before without applying Arborist's per-name exemptions. -/
def Client.manifest (cl : Client) (target : Package.Spec.Request) (full := false) :
    IO (Except PackageError Packument) := do
  let now ← DiskCache.clock
  cl.selectResponse target now (← cl.packument target full)

/-- A compact 404 leaves the full metadata request to the batch scheduler.
    Selection and error formatting are shared with the ordinary lookup. -/
def Client.firstManifest (cl : Client) (target : Package.Spec.Request) :
    IO (Option (Except PackageError Packument)) := do
  let now ← DiskCache.clock
  let some packet ← cl.firstPackument target false | return none
  return some (← cl.selectResponse target now packet)

end Vnpm.Runtime.HttpClient
