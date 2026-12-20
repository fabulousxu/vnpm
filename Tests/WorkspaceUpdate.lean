import Vnpm.Proofs.WorkspaceUpdate

namespace Tests.WorkspaceUpdate

open Vnpm Config Install.WorkspaceUpdate

def run : IO Unit := do
  let cfg := Layers.set {} .defaults {bindings := [("workspaces-update",.flag true),("save",.flag true)]}
  let names := ["aa","@scope/b"]
  let some p := plan cfg names | throw (IO.userError "default workspace update skipped")
  unless !p.save && p.change.update == names && p.change.workspaces.isEmpty &&
      (plan cfg []).isNone && (plan (cfg.set .cli {bindings := [("workspaces-update",.flag false)]}) names).isNone do
    throw (IO.userError "wrong workspace update scope")
  for src in [Source.project,.cli,.env] do
    for save in [true,false] do
      let some p := plan (cfg.set src {bindings := [("save",.flag save)]}) names |
        throw (IO.userError "explicit workspace update skipped")
      unless p.save == save do throw (IO.userError "incorrect workspace update save option")
  let strict := cfg.set .cli {bindings := [("allow-scripts",.text "native"),("strict-allow-scripts",.flag true)]}
  unless forbidden strict names && !(forbidden strict []) &&
      !(forbidden (strict.set .env {bindings := [("ignore-scripts",.flag true)]}) names) do
    throw (IO.userError "workspace script preflight")
  IO.println "Workspace update selection, save defaults and strict preflight passed."

end Tests.WorkspaceUpdate
