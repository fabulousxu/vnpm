import Lean.Data.Json
import Vnpm.Runtime.Cache

namespace Tests.CacheProbe

open Vnpm Vnpm.Runtime.DiskCache

def check (raw : String) : IO Lean.Json := do
  let .ok spec := Json.parse raw | throw (IO.userError "invalid cache request")
  let root := System.FilePath.mk (spec.text "root")
  let key := spec.text "key"
  let time := (spec.get "time").render.toInt?
  match spec.text "op" with
  | "put" =>
    let some data := Binary.decode64 (spec.text "data") | throw (IO.userError "invalid input bytes")
    let e ← put root key data (spec.get? "metadata") time
    return .str e.integrity
  | "forget" =>
    forget root key time
    return .null
  | "ls" =>
    let keys := (← entries root).toList.map (·.1)
    return Lean.toJson (keys.mergeSort (· ≤ ·))
  | "get" =>
    match ← get root key with
    | .error e => return .arr #[.str "error", .str e.code]
    | .ok (e, v) => return Lean.toJson [e.encode.render, Binary.base64 v.data]
  | _ => throw (IO.userError "unknown cache operation")

end Tests.CacheProbe
