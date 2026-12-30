import Lean.Data.Json
import Vnpm.Runtime.Fetch

namespace Tests.FetchProbe

open Vnpm Config Vnpm.Runtime.HttpClient Registry.Http

def check (raw : String) : IO Lean.Json := do
  let .ok obj := Json.parse raw | throw (IO.userError "invalid request")
  let flag := fun key => obj.get key == .bool true
  let bindings : Bindings := [("cache", .text (obj.text "cache")), ("fetch-retries", .number 0),
    ("offline", .flag (flag "offline")), ("prefer-offline", .flag (flag "preferOffline")),
    ("prefer-online", .flag (flag "preferOnline"))]
  let cfg := Layers.set {} .cli {bindings}
  let defs := [("user-agent", "vnpm-test"), ("npm-auth-type", "web"), ("npm-command", "fetch-test"),
    ("accept", "*/*"), ("accept-encoding", "gzip,deflate"), ("connection", "keep-alive")]
  let client : Client := {
    cfg, command := "fetch-test", platform := ⟨"24","linux","x64"⟩, headers := defs
    notices := ← IO.mkRef {}, proxy := {}, gitRefs := ← IO.mkRef [], nodeExe := ""}
  let req : Request := {url := obj.text "url", headers := Registry.ResponseCache.headersOf obj "headers"}
  match ← client.fetch req with
  | .error e => return Lean.toJson ["error", e.code]
  | .ok r =>
    if r.status >= 400 then return Lean.toJson ["error", "E" ++ toString r.status]
    return Lean.toJson [toString r.status, Binary.base64 r.body]

/-- Exercise the optional package reader directly. A missing transport must
    be visible in the test result even if a normal client would fall back. -/
def packageRead (raw : String) : IO Lean.Json := do
  let .ok obj := Json.parse raw | throw (IO.userError "invalid package read")
  let req : Request := {url := obj.text "url", headers := Registry.ResponseCache.headersOf obj "headers"}
  match ← PackageRead.read? req none none none "" 30000 with
  | none => return .null
  | some (.error e) => return Lean.toJson ["error", e.code, e.message]
  | some (.ok r) =>
    return Lean.Json.mkObj [("url", .str r.url), ("status", Lean.toJson r.status),
      ("reason", .str r.reason), ("headers", Lean.toJson r.headers), ("body", .str (Binary.base64 r.body))]

end Tests.FetchProbe
