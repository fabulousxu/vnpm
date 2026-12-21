import Lean.Data.Json
import Vnpm.Runtime.Digest
import Vnpm.Data.Json

namespace Tests.IntegrityProbe

open Vnpm

def check (raw : String) : IO Lean.Json := do
  let .ok d := Json.parse raw | throw (IO.userError "invalid check request")
  let some data := Binary.decode64 (d.text "data") | throw (IO.userError "invalid data encoding")
  let sri := d.text "sri"
  let size := (d.text "size").toNat?
  let expected := Integrity.parse sri
  let value := if expected.isEmpty then Lean.Json.null else .str (Integrity.render expected)
  let priority := Lean.toJson ((Integrity.strongest expected).map (·.label))
  let result ← match ← Runtime.verify sri data size with
    | .error e => pure (Lean.toJson [e.code, e.message])
    | .ok v => pure (Lean.toJson ["ok", v.measured.render, Binary.hex v.data])
  return .arr #[value, priority, result]

end Tests.IntegrityProbe
