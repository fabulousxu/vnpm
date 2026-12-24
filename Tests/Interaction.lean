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
  unless Config.CI.server " \uFEFFhttps://GitHub。COM/path " "\u00a0github-hosted " == "dotcom-hosted" &&
      Config.CI.server "wss:/%67he.com" "other" == "ghecom" &&
      Config.CI.server "file://localhost/readme" "" == "" &&
      Config.CI.server "data:notes://github.com" "" == "" &&
      Config.CI.server "https://github.com:65536" "self-hosted" == "" &&
      Config.CI.server "http://[::1]:8080" "" == "ghes" do
    throw (IO.userError "CI server name from URL components")
  let pair := [("JENKINS_URL","example"), ("BUILD_ID","0"), ("GITHUB_ACTIONS","1")]
  unless Config.CI.vendor pair == some "jenkins" && ci pair &&
      Config.CI.github pair && !ci (("CI","false") :: pair) &&
      Config.CI.vendor [("BUILD_ID","0")] == none && ci [("BUILD_ID","0")] &&
      !ci [("JENKINS_URL","example")] && ci [("NOW_BUILDER","1")] &&
      ci [("VERCEL","1")] && interaction "sh" "sh" true pair == .disabled do
    throw (IO.userError "general markers, vendor precedence and interactive mode")
  IO.println "Exec CI markers, explicit opt-out and shell selection passed."

end Tests.Interaction
