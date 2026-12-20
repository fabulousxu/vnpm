import Vnpm.Install.QuickAudit

namespace Tests.QuickAudit

open Vnpm Config Install.QuickAudit

def run : IO Unit := do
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
