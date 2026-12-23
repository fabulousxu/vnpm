import Vnpm.Lifecycle.Version
import Vnpm.Lifecycle.Shell
import Vnpm.Lifecycle.Policy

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
  IO.println "Lifecycle ordering, environment and shell arguments passed."

end Tests.Lifecycle
