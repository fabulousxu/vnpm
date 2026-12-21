import Lean.Data.Json
import Vnpm.Runtime.Archive
import Vnpm.Data.Base64

namespace Tests.ArchiveProbe

open Vnpm

def check (raw : String) : IO Lean.Json := do
  let some bytes := Binary.decode64 raw | throw (IO.userError "invalid probe bytes")
  match ← Vnpm.Runtime.Archive.read bytes with
  | .error msg => return .str msg
  | .ok entries =>
    let rows := entries.map fun e =>
      Lean.Json.arr #[.str e.path.text, Lean.toJson e.mode, Lean.toJson e.directory, .str (Binary.base64 e.bytes)]
    let pkg := (Archive.Tar.manifest entries).toOption.map (fun data => data.render)
    return .arr #[.arr rows, Lean.toJson pkg]

end Tests.ArchiveProbe
