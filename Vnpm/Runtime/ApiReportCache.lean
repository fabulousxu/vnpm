import Vnpm.Api.ArbReportCache
import Vnpm.Runtime.AuditGraph
import Vnpm.Runtime.ApiStore

namespace Vnpm.Runtime.ApiReportCache
open Vnpm.Api

def read (root key : String) : IO Result := do
  let some entry ← DiskCache.lookup root key | return .ok .null
  let .ok data ← DiskCache.read root entry.integrity none (some limit) | return .ok .null
  let some raw := String.fromUTF8? data.data | return .error invalid
  return .ok (.str raw)

def write (root key text : String) : IO Result := do
  AuditGraph.storeText root key text
  return .ok .null

def run (request : Json) : IO Result := do
  try
    ArbReportCache.execute request ApiStore.safeParents read write
  catch e =>
    return .error {code := "ECACHE",message := e.toString}

end Vnpm.Runtime.ApiReportCache
