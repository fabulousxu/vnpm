import Vnpm.Proofs.Interaction
import Vnpm.Data.Object
import Lean.Data.Json

namespace Tests.Interaction

open Vnpm Exec

def probe (raw : String) : Lean.Json := Id.run do
  let .ok doc := Json.parse raw | return .null
  let env := doc.fields.map fun (key,value) => (key,value.string?.getD "")
  return Lean.toJson (ci env)

def agentProbe (raw : String) : Lean.Json := Id.run do
  let .ok doc := Json.parse raw | return .null
  let env := doc.fields.map fun (key,value) => (key,value.string?.getD "")
  return Lean.toJson [Lean.toJson (Config.CI.agent env),Lean.toJson (Config.CI.github env),
    Lean.toJson (Config.CI.gitlab env),Lean.toJson (Config.CI.circle env)]

def run : IO Unit := do
  let env := [("ALPIC_HOST","true"),("CI","false")]
  unless interaction "sh" "sh" true env == .introduce &&
      interaction "sh" "sh" true [("BUILD_NUMBER","0")] == .disabled &&
      interaction "bash" "sh" true [("CI","yes")] == .run &&
      interaction "sh" "sh" false [("CI","yes")] == .run &&
      !ci [("CI_NAME",""),("TASK_ID","present")] &&
      !ci [("NODE","/app/.heroku")] && ci [("NODE","/usr/app/.heroku/node/bin/node")] do
    throw (IO.userError "exec terminal mode or CI detection")
  IO.println "Exec CI markers, explicit opt-out and shell selection passed."

end Tests.Interaction
