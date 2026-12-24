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
  -- Plain config.env keeps typed assignments. Process environments use
  -- the JS string conversion even for empty and singleton path arrays.
  let ctx : Context := ⟨"/project", "/home", "/app", "/node",
    [("EDITOR","old"), ("NODE_OPTIONS","old"), ("npm_config_node_gyp","old")], []⟩
  let paths : Paths := ⟨"/project","/global"⟩
  let arrays := (({} : Layers).set .defaults {bindings := [
      ("audit",.flag true), ("depth",.null), ("before",.null), ("include",.emptyList)]}).set
    .user {bindings := [("audit",.array [.bool true]), ("depth",.array [.null]),
      ("before",.array [.str "x",.null,.str "y"]), ("include",.array []),
      ("editor",.array [.str "a",.str "b"]), ("node-options",.array []),
      ("node-gyp",.flag false)]}
  let env := Export.fields ctx arrays paths "/app/bin/npm-cli.js"
  let process := Export.apply ctx arrays paths "/app/bin/npm-cli.js"
  unless env.lookup "EDITOR" == some (.array [.str "a",.str "b"]) &&
      env.lookup "NODE_OPTIONS" == some (.array []) &&
      env.lookup "npm_config_node_gyp" == some (.flag false) &&
      process.lookup "EDITOR" == some "a,b" && process.lookup "NODE_OPTIONS" == some "" &&
      process.lookup "npm_config_node_gyp" == some "false" &&
      process.lookup "npm_config_audit" == some "true" && process.lookup "npm_config_depth" == some "" &&
      process.lookup "npm_config_before" == some "x\n\n\n\ny" && (process.lookup "npm_config_include").isNone do
    throw (IO.userError "shape-sensitive environment assignment")
  let reset := arrays.set .cli {bindings := [("audit",.flag true),("before",.text "2024-01-01")]}
  unless Export.entry? reset "audit" == some ("npm_config_audit","true") &&
      (Export.entry? reset "before").isNone && !Export.sameSetting reset arrays "audit" do
    throw (IO.userError "scalar default over singleton array")
  -- @npmcli/config/lib/set-envs.js writes values in insertion order,
  -- including the version appended by loadDefaults before the direct assignments.
  let parent := {ctx with env := [("HOME","old"),("npm_execpath","outer"),("K","k"),
    ("EDITOR","outer-editor"),("K","shadowed")]}
  let minimal := (({} : Layers).set .defaults
    {bindings := [("npm-version",.text "installed")]}).set .cli
      {bindings := [("editor",.text "new-editor"),("tag",.text "first")]}
  let child := Export.apply parent minimal paths "/cli"
  unless child.map Prod.fst == ["HOME","npm_execpath","K","EDITOR","INIT_CWD",
      "npm_config_tag","npm_config_editor","npm_config_npm_version","npm_config_global_prefix",
      "npm_config_local_prefix","npm_config_node_gyp","npm_node_execpath","NODE"] &&
      child.lookup "HOME" == some ctx.home && child.lookup "npm_execpath" == some "/cli" &&
      child.lookup "K" == some "k" && child.lookup "EDITOR" == some "new-editor" &&
      child.lookup "npm_config_npm_version" == some "installed" do
    throw (IO.userError s!"configuration export order: {child}")
  IO.println "Configuration export, source precedence and private key tests passed."

end Tests.Export
