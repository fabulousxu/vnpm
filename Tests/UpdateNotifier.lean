import Lean.Data.Json
import Vnpm.CLI.UpdateNotifier
import Vnpm.Runtime.Http

namespace Tests.UpdateNotifier

open Vnpm Vnpm.CLI.UpdateNotifier

-- test/lib/cli/update-notifier.js, runUpdateNotifier and notification situations.
private def context (d : Json) : Context :=
  let flag := fun key => d.get key == .bool true
  let bindings : Config.Bindings := [
    ("cache", .text (d.text "cache")), ("global", .flag (flag "global")),
    ("update-notifier", .flag (flag "enabled")), ("offline", .flag (flag "offline")),
    ("color", if flag "color" then .text "always" else .flag false)]
  { cfg := Config.Layers.set {} .cli {bindings}
    env := if flag "ci" then [("CI", "true")] else []
    command := d.text "command", argv := (d.get "argv").items.filterMap (·.string?)
    version := d.text "version", node := d.text "node" }

private def localPackument (port : Nat) : IO Json := do
  let request : Registry.Http.Request := {
    url := s!"http://127.0.0.1:{port}/npm", cache := false
    headers := [("pacote-req-type", "packument"), ("pacote-pkg-id", "registry:npm")] }
  let some (.ok response) ← Runtime.HttpClient.PackageRead.read? request none none none "" 10000 |
    throw (IO.userError "local npm lookup failed")
  unless response.status == 200 do throw (IO.userError "local npm lookup refused")
  let some doc := response.json | throw (IO.userError "invalid local npm packument")
  return doc

/-- Run the real notifier with a synthetic clock and a single local npm service.
    A null mtime models stat failure. Failed selectors never reach the service. -/
def probe (raw : String) : IO Lean.Json := do
  let .ok d := Json.parse raw | throw (IO.userError "invalid notifier input")
  let some now := (d.text "now").toInt? | throw (IO.userError "invalid notifier clock")
  let some port := (d.text "port").toNat? | throw (IO.userError "invalid fixture port")
  unless 1024 ≤ port && port ≤ 65535 do throw (IO.userError "unsafe fixture port")
  let events ← IO.mkRef (#[] : Array (String × String))
  let calls ← IO.mkRef (0 : Nat)
  let stats ← IO.mkRef (0 : Nat)
  let host : Host := {
    now := pure now
    modified := fun path => do
      events.modify (·.push ("stat",path))
      let i ← stats.get
      stats.set (i + 1)
      let some mtime := ((d.get "mtimes").items[i]?.bind (·.string?)).bind String.toInt? |
        throw (IO.userError "synthetic stat failure")
      return mtime
    packument := fun spec => do
      events.modify (·.push ("manifest",spec))
      let i ← calls.get
      calls.set (i + 1)
      if (d.get "failures").items.contains (.str (toString i)) then
        throw (IO.userError "synthetic manifest failure")
      localPackument port }
  let message ← CLI.UpdateNotifier.run (context d) host
  return Lean.Json.mkObj [("events", Lean.toJson (← events.get)), ("result", Lean.toJson message)]

def run : IO Unit := do
  let version : SemVer.Version := ⟨1,2,3,[],[]⟩
  unless !due 86400000 (some 0) && due 86400001 (some 0) && due 0 none &&
      !due 0 (some 1) && initial version "1.2.3" == "*" &&
      decideVersion false version "*" "1.1.0" == .retry &&
      decideVersion false version "^1.2.3" "1.1.0" == .done none &&
      decideVersion false version "*" "bad" == .done none do
    throw (IO.userError "notification clock or version boundary")
  let offline := context (.obj [("offline",.bool true), ("enabled",.bool true),
    ("version",.str "1.2.3")])
  let calls ← IO.mkRef (0 : Nat)
  let host : Host := {
    now := do calls.modify (· + 1); return 0
    modified := fun _ => do calls.modify (· + 1); return 0
    packument := fun _ => do calls.modify (· + 1); return .null }
  unless (← CLI.UpdateNotifier.run offline host).isNone && (← calls.get) == 0 do
    throw (IO.userError "offline notification attempted a read")
  IO.println "Update notification clock, release train and offline suppression passed."

end Tests.UpdateNotifier
