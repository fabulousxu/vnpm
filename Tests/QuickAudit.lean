import Vnpm.Runtime.InstallAudit
import Vnpm.Arborist.AuditError
import Vnpm.Runtime.Config

namespace Tests.QuickAudit

open Vnpm Config Install.QuickAudit

-- test/lib/arborist-cmd.js: a builtin npmrc can opt in even outside a package.
private def builtinAudit : IO Unit := IO.FS.withTempDir fun dir => do
  let project := dir / "project"
  let npm := dir / "npm"
  IO.FS.createDir project
  IO.FS.createDir npm
  let ctx : Context := {
    cwd := project.toString, home := (dir / "home").toString, appRoot := npm.toString
    nodeExe := (dir / "bin" / "node").toString, env := [] }
  -- Supplying the temporary prefix keeps ancestor discovery out of the fixture.
  let args : CLI.Argv := { positional := ["install"], options := [("prefix", .text ctx.cwd)] }
  for (rc, source, value, active) in [("", Source.defaults, true, false),
      ("audit=true", .builtin, true, true), ("audit=false", .builtin, false, false)] do
    IO.FS.writeFile (npm / "npmrc") rc
    let cfg ← match ← Runtime.load ctx args with
      | .error err => throw (IO.userError err.message)
      | .ok loaded => pure loaded.config
    let hasPackage ← (project / "package.json").pathExists
    unless !hasPackage && cfg.string "location" == "user" &&
        (cfg.find "audit").map Prod.fst == some source &&
        cfg.flag "audit" == value && enabled cfg "install" hasPackage false false == active do
      throw (IO.userError s!"builtin audit setting without package.json: {rc}")

open Runtime.InstallAudit in
private def waiting : IO Unit := do
  for failed in [true, false] do
    for failedWork in [true, false] do
      let calls ← IO.mkRef 0
      let work : IO Runtime.InstallAudit.Output := do
        calls.modify (· + 1)
        if failedWork then throw (IO.userError "audit failure")
        return (none,"once")
      let ref : Queue ← IO.mkRef .idle
      let opts : Options := {pending := some ref}
      if (← opts.join).isSome then throw (IO.userError "unexpected audit")
      ref.set (.pending work)
      let action := if failed then throw (IO.userError "install failure") else pure 17
      let result ← (opts.withJoin action).toBaseIO
      match result with
      | .ok n => unless !failed && !failedWork && n == 17 do throw (IO.userError "missing failure")
      | .error e =>
        let msg := if failedWork then "audit failure" else "install failure"
        unless (failed || failedWork) && e.toString.contains msg do throw e
      for _ in [:2] do
        match ← opts.join.toBaseIO with
        | .ok (some (none, "once")) => if failedWork then throw (IO.userError "lost audit error")
        | .error e => unless failedWork && e.toString.contains "audit failure" do throw e
        | _ => throw (IO.userError "missing audit reply")
      unless (← calls.get) == 1 do throw (IO.userError "audit restarted")
      ref.set (.pending (opts.join *> work))
      let .error e ← opts.join.toBaseIO | throw (IO.userError "recursive audit wait allowed")
      unless e.toString.contains "Recursive audit wait" && (← calls.get) == 1 do throw e

private def diagnostic : IO Unit := do
  let response : Registry.Http.Response := {
    url := "https://example.invalid/team/-/npm/v1/security/advisories/bulk"
    status := 503, reason := "Service Unavailable", attempts := 2
    headers := [("Set-Cookie","secret-one"),("x-fetch-attempts","88"),("X-Other","secret-two")]
    body := "{\"request\":{\"Authorization\":\"secret-three\"}}".toUTF8 }
  let status := Arborist.AuditError.describe (.status response) false
  unless !status.contains "secret-" && status.contains "pkgid: 'bulk'" &&
      status.contains "'x-fetch-attempts': [ '2' ]" && status.contains "code: 'E503'" do
    throw (IO.userError "audit HTTP projection")
  let network := Arborist.AuditError.describe (.request "ETIMEDOUT" "timeout") false
  let invalid := Arborist.AuditError.describe (.invalid "no JSON") false
  unless network.contains "type: 'system'" && network.contains "code: 'ETIMEDOUT'" &&
      invalid.contains "type: 'invalid-json'" && invalid.contains "code: 'FETCH_ERROR'" &&
      !network.contains "headers:" && !invalid.contains "headers:" do
    throw (IO.userError "wrong audit request failure")

def run : IO Unit := do
  builtinAudit
  diagnostic
  waiting
  let label := Runtime.AuditGraph.labelKey
  unless label "security-advisory:p:17" == "security-advisory:p:17" &&
      label "p:\r\nline" == "p:\\r\\nline" && !(label "p:\x1b[31m").contains '\x1b' &&
      label "npm_123456789012345678901234567890123456" == "npm_***" do
    throw (IO.userError "unsafe advisory timer label")
  let base := ({} : Layers).set .defaults {bindings := [("audit",.flag true),("location",.text "user")]}
  let cfg := base.set .cli {bindings := [("audit",.flag true)]}
  let user := base.set .user {bindings := [("location",.text "user")]}
  let globalCfg := base.set .cli {bindings := [("global",.flag true)]}
  unless enabled base "install" true false false && !enabled base "install" false false false &&
      !enabled user "install" true false false && !enabled globalCfg "install" true false false &&
      enabled cfg "install" false false false && !enabled cfg "install" true true false &&
      enabled base "exec" false false true && !enabled cfg "version" true false false do
    throw (IO.userError "quick audit settings")
  let r : Audit.Report := {findings := [{name := "p",severity := .critical}],flags := [{}]}
  let cfg := base.set .cli {bindings := [("json",.flag true)]}
  let .ok full := output cfg true (some r) [] {} {} 0 false | throw (IO.userError "full audit")
  let .ok summary := output cfg false (some r) [.str "example"] {} {} 0 false |
    throw (IO.userError "audit metadata")
  let .ok fullDoc := Json.parse full.stdout | throw (IO.userError "invalid full audit")
  let .ok shortDoc := Json.parse summary.stdout | throw (IO.userError "invalid install audit")
  unless full.exitCode == 1 && summary.exitCode == 0 && fullDoc.get "audit" == r.json &&
      shortDoc.get "audit" == r.metadata && shortDoc.get "unreviewedScripts" == .arr [.str "example"] do
    throw (IO.userError "reify audit reporting")
  let silent := base.set .cli {bindings := [("loglevel",.text "silent")]}
  let .ok result := output silent true (some r) [] {} {} 0 false | throw (IO.userError "silent audit")
  unless result.stdout.isEmpty && result.exitCode == 1 do throw (IO.userError "silent exit status")

end Tests.QuickAudit
