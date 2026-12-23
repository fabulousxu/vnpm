import Vnpm.Config.Export

namespace Tests.Export

open Vnpm.Config

def run : IO Unit := do
  -- workspaces/config/lib/set-envs.js, RFC 90: explicit defaults reset the
  -- parent environment. Private and workspace settings must not be added.
  let cfg := (({} : Layers).set .defaults { bindings := [("audit", .flag true)] }).set
    .env { bindings := [("audit", .flag false), ("tag", .text "next")] }
  let cfg := cfg.set .cli { bindings := [("audit", .flag true), ("workspace", .text "demo"),
    ("_auth", .text "ignored"), ("//example.test/:_authToken", .text "fixture"),
    ("@scope:registry", .text "https://example.test"), ("include", .text "peer"),
    ("include", .text "dev"), ("git-tag-version", .flag false)] }
  let updates := Export.variables cfg
  unless updates.length == 3 && updates.lookup "npm_config_audit" == some "true" &&
      updates.lookup "npm_config_include" == some "dev\n\npeer" &&
      updates.lookup "npm_config_git_tag_version" == some "" do
    throw (IO.userError s!"invalid exports: {updates}")
  let data := cfg.set .project {bindings := [
    ("tools",.record true [("name",.str "tool")]),
    ("tags",.array [.str "a",.arr [.str "b",.bool true],.obj []])]}
  let vars := Export.variables data
  unless (vars.lookup "npm_config_tools").isNone &&
      vars.lookup "npm_config_tags" == some "a\n\nb\n\ntrue\n\n" do
    throw (IO.userError "nested arrays and sections in the child environment")
  IO.println "Configuration export, source precedence and private key tests passed."

end Tests.Export
