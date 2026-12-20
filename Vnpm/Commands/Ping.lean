import Vnpm.CLI.RegistryError
import Vnpm.Runtime.Http
import Vnpm.Runtime.Cache

namespace Vnpm.Ping

open CLI Config Vnpm.Runtime Registry.Http

def request (cfg : Layers) : Request :=
  {url := joinUrl (HttpClient.registry cfg) "/-/ping", cache := false}

def result (cfg : Layers) (registry : String) (details : Json) (time : Nat) : CLI.Result := Id.run do
  let pong := ScriptLog.line cfg "notice" "PONG"
  let duration := pong (toString time ++ "ms")
  if cfg.flag "json" then
    let data := Json.obj [("registry", .str registry), ("time", .num ⟨time, 0⟩), ("details", details)]
    return {stdout := data.render "  " ++ "\n", stderr := duration}
  if details == .null then
    let err := commandError cfg "" "Cannot convert undefined or null to object"
    return {err with stderr := duration ++ err.stderr}
  let more := if (Package.Update.entries details).isEmpty then "" else pong (details.render "  ")
  return {stderr := duration ++ more}

def run (loaded : Loaded) : IO Result := do
  let cfg := loaded.config
  let registry := redact (cfg.string "registry")
  let ping := ScriptLog.line cfg "notice" "PING" registry
  let cl ← match ← HttpClient.client loaded "ping" with
    | .error e => return commandError cfg e.code e.message
    | .ok value => pure value
  let req := request cfg
  let start ← DiskCache.clock
  match RegistryError.check cfg req (← cl.get req) with
  | .error e => return {e with stderr := ping ++ e.stderr}
  | .ok res =>
    let details := res.json.getD (.obj [])
    let out := result cfg registry details ((← DiskCache.clock) - start).toNat
    return {out with stderr := ping ++ RegistryError.notice cfg res ++ out.stderr}

end Vnpm.Ping
