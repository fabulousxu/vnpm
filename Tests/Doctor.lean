import Lean.Data.Json
import Vnpm.Doctor.Permission
import Vnpm.Runtime.Http

namespace Tests.Doctor

open Vnpm Vnpm.Doctor

/-- test/lib/commands/doctor.js injects process versions, a Git lookup,
    filesystem observations, cache counters and errors from the transport.
    Run the same production checks and summary on those inputs. -/
private def snapshot (j : Json) : Lean.Json := Id.run do
  let cfg := Config.Layers.set {} .cli {bindings := [
    ("loglevel", .text (j.text "loglevel")), ("color", .text (j.text "color")),
    ("registry", .text (j.text "registry")), ("proxy", .text (j.text "proxy"))]}
  let paths : Config.Paths := ⟨j.text "prefix", j.text "global"⟩
  let base := cfg.string "registry"
  let proxy := Registry.Proxy.settings cfg []
  let failed := fun (key : String) => (j.get? key).map fun e =>
    match e.get? "reason" with
    | some (.str reason) =>
      Vnpm.Runtime.HttpClient.requestFailure (base ++ "-/ping") (e.text "code") reason
    | _ => (⟨e.text "code", e.text "message"⟩ : Registry.Http.Failure)
  let selected := actions ((j.get "args").items.filterMap Json.string?) false
  let mut reports := #[]
  for c in selected do
    let result : Report ← match c with
      | .ping =>
        let status := match failed "pingError" with
          | some err => pingError proxy (base ++ "-/ping") err
          | none => .ok ""
        pure ⟨c, status, ""⟩
      | .npm =>
        let status := match failed "npmError" with
          | some err => versionError proxy (base ++ "npm") "FetchError" err
          | none => npmVersion (j.text "npm") (j.text "latest")
        pure ⟨c, status, ""⟩
      | .node =>
        let status := match failed "nodeError" with
          | some err => versionError proxy "https://nodejs.org/dist/index.json" "FetchError" err
          | none => nodeVersion (j.text "node") (j.get "releases")
        pure ⟨c, status, ""⟩
      | .registry => pure ⟨c, registry base, ""⟩
      | .git => pure ⟨c, .ok (j.text "git"), ""⟩
      | .bin => pure ⟨c, .ok (paths.globalPrefix ++ "/bin"), ""⟩
      | .verify =>
        let stats := j.get "stats"
        let .num n := stats.get "verifiedContent" | return .null
        pure (verified cfg n.mantissa.toNat stats "")
      | _ =>
        let some req := requirements cfg paths c | return .null
        pure ⟨c, permission req (issues req req.root {}), ""⟩
    reports := reports.push result
  let result := summary cfg reports.toList
  return .arr #[Lean.toJson result.exitCode.toNat, .str result.stdout, .str result.stderr]

def probe (v : String) : Lean.Json := Id.run do
  let .ok j := Json.parse v | return .null
  if let some f := j.get? "fixture" then return snapshot f
  let latest := nodeVersion (j.text "current") (j.get "data")
  let result := match latest with
    | .ok text => Lean.toJson (true, text)
    | .error text => Lean.toJson (false, text)
  let selected := actions ((j.get "params").items.filterMap Json.string?) (j.get "windows" == .bool true)
  return .arr #[result, Lean.toJson (selected.map Check.title)]

def run : IO Unit := do
  for code in ["", "TEST", "404", "E0", "E50", "E0000", "E5X0", "E+42", "e404"] do
    unless pingFailure code "test failure" == "test failure" do
      throw (IO.userError "doctor non-HTTP ping failure")
  unless pingFailure "E404" "missing" == "404 missing" &&
      pingFailure "E005" "test" == "005 test" do
    throw (IO.userError "doctor HTTP ping failure")
  let url := "https://registry.npmjs.org/-/ping"
  let proxy : Registry.Proxy.Settings := {explicit := "ssh://sample@127.0.0.1:5/ignored?x=test"}
  let diagnostic := fun settings code => proxyFailure? settings url code "Invalid proxy URL"
  unless diagnostic proxy "ERR_INVALID_URL" ==
        some "Invalid protocol `ssh:` connecting to proxy `127.0.0.1:5`" &&
      diagnostic {proxy with noProxy := ["npmjs.org"]} "ERR_INVALID_URL" == none &&
      diagnostic {proxy with explicit := "http://127.0.0.1"} "ERR_INVALID_URL" == none &&
      diagnostic proxy "ENOTCACHED" == none do
    throw (IO.userError "doctor proxy selection and safe error text")
  -- test/lib/commands/doctor.js: owner, missing directories, modes and failed readdir.
  let req : Requirement := ⟨"/p", true, 7, true⟩
  unless issues req "/p" {missing := true} == [] &&
      issues req "/p" {owned := false} == [⟨"warn", "should be owner of /p"⟩] &&
      issues req "/p" {denied := true} ==
        [⟨"error", "Missing permissions on /p (expect: readable, writable, executable)"⟩] &&
      issues req "/p" {readError := true} == [⟨"warn", "error reading directory /p"⟩] &&
      issues req "/p" {statError := true} == [⟨"warn", "error getting info for /p"⟩] &&
      issues {req with own := false} "/p" {owned := false} == [] do
    throw (IO.userError "doctor permission issues")
  unless actions ["ping","connection","registry"] false == [.ping,.registry] &&
      actions ["cache","permissions"] true == [] &&
      actions ["environment","unknown"] false == [.git,.bin] &&
      (registry "https://registry.npmjs.org/").isOk && !(registry "http://localhost/").isOk do
    throw (IO.userError "doctor groups or default registry")
  let cfg := Config.Layers.set {} .user {bindings := [
    ("cache", .text "/a"), ("otp", .text "sample"), ("//nodejs.org/:_authToken", .text "sample")]}
  unless (nodeConfig cfg).string "cache" == "/a" && (nodeConfig cfg).get "otp" == none &&
      (nodeConfig cfg).get "//nodejs.org/:_authToken" == none do
    throw (IO.userError "doctor release index credentials")

end Tests.Doctor
