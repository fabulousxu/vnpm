import Vnpm.Lifecycle.Version
import Vnpm.Lifecycle.Shell
import Vnpm.Lifecycle.Policy
import Vnpm.Runtime.Script

namespace Tests.Lifecycle

open Vnpm Vnpm.Lifecycle

def run : IO Unit := do
  let entries : Config.Bindings :=
    [("allow-scripts", .array [.str "p, q", .str "", .null, .bool true, .arr [.str "ignored"],
      .str "　r, p"]), ("unrelated", .text "ignored"), ("allow-scripts", .text "first")]
  let cfg := ({} : Config.Layers).set .project {bindings := entries}
  unless Policy.entriesAt cfg .project == ["first", "p", "q", "r", "p"] &&
      Policy.entriesAt cfg .env == [] && !Policy.projectConflict cfg &&
      Policy.projectConflict (cfg.set .cli {bindings := entries}) do
    throw (IO.userError "allow-scripts strings, order and source")
  let pkg := Json.obj [("version", .str "1.0.0"), ("scripts", .obj [("preversion", .str "a"),
    ("version", .str "b"), ("postversion", .str "c")])]
  let new := Package.Bump.manifest pkg "1.0.1"
  unless versionSteps pkg "1.0.1" false == [
      .event "preversion" pkg (.str "a"), .save new, .event "version" new (.str "b"),
      .git, .event "postversion" new (.str "c")] &&
      versionSteps pkg "1.0.1" true == [.save new, .git] do
    throw (IO.userError "version lifecycle order")
  -- lib/commands/run.js exports COLOR using stdout, including when
  -- stderr is redirected independently of the script output.
  let host : Config.Context := {
    cwd := "/app", home := "/user", appRoot := "/npm", nodeExe := "/bin/node"
    env := [("COLOR","old"),("COLOR","stale")] }
  for out in [true,false] do
    for err in [true,false] do
      let cfg := ({streams := ⟨out,err,none⟩} : Config.Layers).set .defaults
        {bindings := [("color",.flag true)]}
      for (color, enabled) in [(Config.Value.flag true,out),(.flag false,false),(.text "always",true)] do
        let effective := cfg.set .cli {bindings := [("color",color)]}
        let vars := commandEnv host cfg effective ⟨"/app","/global"⟩ "/npm/bin" "run" ⟨"24","linux","x64"⟩
        unless vars.filter (·.1 == "COLOR") == [("COLOR",if enabled then "1" else "0")] do
          throw (IO.userError "ambiguous lifecycle COLOR override")
  let inv : Invocation := {
    dir := "/work/p", pkg, event := "test", script := "echo", args := ["one two", "x'y", "$var"] }
  let env := inv.env "/app" [("PATH", "/bin")]
  unless inv.command == "echo 'one two' 'x'\\''y' '$var'" &&
      env.lookup "npm_lifecycle_event" == some "test" &&
      env.lookup "npm_package_json" == some "/work/p/package.json" &&
      env.lookup "npm_package_version" == some "1.0.0" &&
      env.lookup "npm_package_scripts_version" == none &&
      ((env.lookup "PATH").getD "").startsWith "/work/p/node_modules/.bin:/work/node_modules/.bin:" do
    throw (IO.userError "lifecycle execution environment")
  -- run-script/lib/{package-envs,make-spawn-args,set-path}.js
  let inherited := [("X","outer"),("npm_package_config_x_0","original"),
    ("npm_lifecycle_event","previous"),("X","shadowed"),("Path","/a:/a::/b:"),("PATH","/a:/c:/c")]
  let inner := {inv with
    pkg := .obj [("config", .obj [("x_0", .str "earlier"), ("x", .arr [.bool false, .bool true]),
      ("x_1",.null), ("empty",.arr [])]), ("description",.str "private")],
    extra := [("Y","original"),("X","inner"),("npm_lifecycle_event","overridden"),("Y","inner")]}
  let vars := inner.withPaths "/app" inherited []
  let paths := "/app/node_modules/@npmcli/run-script/lib/node-gyp-bin:/a:/a::/b::/c:/c"
  unless vars == [("X","inner"), ("npm_package_config_x_0",""), ("npm_lifecycle_event","test"),
      ("Path",paths), ("PATH",paths), ("Y","inner"), ("npm_package_config_x_1",""),
      ("npm_package_json","/work/p/package.json"), ("npm_lifecycle_script","echo"),
      ("npm_config_node_gyp","/app/node_modules/node-gyp/bin/node-gyp.js")] &&
      Config.Environment.ordered [("k","first"),("k","later")] [] == [("k","first")] &&
      (Config.Environment.ordered ([] : Config.Environment) []).isEmpty do
    throw (IO.userError "package key order, collisions or inherited PATH spelling")
  let wide := (List.range 8192).map (fun i => (toString i,"old"))
  let updates := wide.reverse.map (fun (key,_) => (key,"new"))
  unless Config.Environment.ordered wide updates == updates.reverse do
    throw (IO.userError "large ordered environment failed to retain original positions")
  let fake := Json.obj [("NODE_ENV", .str "unexpected"), ("npm_lifecycle_event", .str "fake"),
    ("npm_config_node_gyp", .str "fake"), ("json", .str "/wrong"), ("PATH", .str "/wrong")]
  let child := {inv with pkg := .obj [("config",fake), ("scripts",fake), ("other",fake)]}
  let base := [("NODE_ENV","original"),("npm_config_node_gyp","outer")]
  let custom := Runtime.Script.processEnv child "/app" base "/custom"
  let bare := Runtime.Script.processEnv child "/app" [] ""
  let overridden := Runtime.Script.processEnv
    {child with extra := [("NODE_ENV","old"),("NODE_ENV","override")]} "/app" base ""
  unless custom.lookup "NODE_ENV" == some "original" &&
      custom.lookup "npm_lifecycle_event" == some child.event &&
      custom.lookup "npm_package_json" == some "/work/p/package.json" &&
      custom.lookup "npm_config_node_gyp" == some "/custom" &&
      custom.lookup "npm_package_config_NODE_ENV" == some "unexpected" &&
      custom.lookup "npm_package_config_PATH" == some "/wrong" &&
      custom.lookup "npm_package_other_NODE_ENV" == none &&
      custom.lookup "npm_package_scripts_json" == none && custom.lookup "PATH" == none &&
      bare.lookup "NODE_ENV" == none &&
      bare.lookup "npm_config_node_gyp" == some "/app/node_modules/node-gyp/bin/node-gyp.js" &&
      overridden.lookup "NODE_ENV" == some "override" do
    throw (IO.userError "lifecycle fields shadowed by package keys or incorrect explicit overrides")
  IO.println "Lifecycle ordering, environment and shell arguments passed."

end Tests.Lifecycle
