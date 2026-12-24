import Vnpm.Config.Export
import Vnpm.Commands.Config

namespace Tests.Edit

open Vnpm Vnpm.Config

def run : IO Unit := do
  -- test/lib/commands/config.js "config set key1 value1 key2=value2 key3".
  let rawScope := "tag=${TAG}\nscope=${TEAM}\n"
  let user : Layer := {
    raw := some rawScope, path := some "/home/example/.npmrc"
    bindings := [("scope", .text "demo"),("tag", .text "next")] }
  let cfg := ({} : Layers).set .user user
  let current := normalizeScope cfg
  unless current.find "scope" == some (.user,.text "@demo") &&
      (current.atSource .user).raw == some rawScope &&
      Ini.encode (current.atSource .user).document == "tag=${TAG}\nscope=@demo\n" &&
      (normalizeScope current).find "scope" == current.find "scope" do
    throw (IO.userError "winning scope and original snapshot")
  let hidden := normalizeScope (cfg.set .cli {bindings := [("scope",.text "other")]})
  unless hidden.find "scope" == some (.cli,.text "@other") &&
      Ini.encode (hidden.atSource .user).document == rawScope &&
      (hidden.atSource .cli).pendingScope.isNone do
    throw (IO.userError "a command-line scope rewrote a lower source")
  -- definitions.js "global" / "location", config.js "config delete".
  let forced := cfg.set .user {bindings := [("global",.flag true)]}
  let destination := fun bindings => Edit.destination (forced.set .cli {bindings})
  unless (destination [("location",.text "project")]).target == .text "global" &&
      (destination [("global",.flag false),("location",.text "project")]).target == .text "global" &&
      (destination [("location",.text "project"),("global",.flag false)]).target == .text "project" do
    throw (IO.userError "write target lost assignment order")
  let ctx : Context := ⟨"/project","/home/example","/app","/node",[],[]⟩
  let masked := (cfg.set .defaults { bindings := [("color",.flag true)] }).set .user
    { bindings := [("color",field ctx "color" (.text " undefined "))] }
  unless masked.get "color" == some .undefined && masked.render "color" == "undefined" &&
      (masked.publicJson.fields.lookup "color").isNone &&
      field ctx "tag" (.text "undefined") == .text "undefined" &&
      field ctx "color" (.text "null") == .null &&
      Export.encode .undefined == "" do
    throw (IO.userError "undefined visibility and literal string")
  let list := Ini.fileValue ctx "omit" false (.arr [.str "dev",.str "undefined",.null])
  unless list.values == [.text "dev",.undefined,.null] && list.json == .arr [.str "dev",.null,.null] do
    throw (IO.userError "undefined in a list did not keep its index")
  IO.FS.withTempDir fun dir => do
    let path := dir / ".npmrc"
    let raw := "tag=user\n"
    IO.FS.writeFile path raw
    for target in [Value.undefined,.null,.flag false,.text "cli",.text "env",.text "default",
        .text "builtin",.text "not-a-location"] do
      let layer : Layer := {path := some path.toString, raw := some raw, bindings := [("location",target)]}
      let loaded : Runtime.Loaded := {ctx, config := cfg.set .user layer, paths := ⟨"/p","/g"⟩}
      for operation in [Edit.Operation.set [("tag","next")], .delete ["tag"]] do
        let result ← ConfigCommand.mutate loaded operation
        unless result.exitCode == 1 && (← IO.FS.readFile path) == raw do
          throw (IO.userError "invalid destination wrote the fallback file")
  let changes := Edit.keyValues ["access", "restricted", "all=false", "audit"]
  let raw := "# comment\r\naccess=public\nall=true\naudit=true\nuser-agent=${HOME}\n"
  let doc := Ini.decode raw
  let .ok updated := Edit.edit doc (.set changes) | throw (IO.userError "rejected valid keys")
  unless Ini.encode updated == "access=restricted\nall=false\nuser-agent=${HOME}\n" do
    throw (IO.userError "INI raw field preservation")
  let .error _ := Edit.edit doc (.set [("tag", "t"), ("bogus", "x")]) |
    throw (IO.userError "accepted invalid batch")
  let .ok empty := Edit.edit updated (.delete ["user-agent", "all", "access"]) |
    throw (IO.userError "delete")
  unless (Ini.encode empty).isEmpty && (Edit.keyError? "production").isSome &&
      (Edit.keyError? "//host/:_authToken").isNone && (Edit.keyError? "@team:registry").isNone do
    throw (IO.userError "config mutations")
  -- config.set validates parsed values, but saves the user's spelling.
  for raw in ["0","1","2024-02-29","03/14/2024","2024-11-03T01:30","null","invalid"] do
    let .ok saved := Edit.edit doc (.set [("before",raw),("all",""),("tag","next")])
      | throw (IO.userError "Date config mutation")
    unless saved.entries.lookup "before" == some (.str raw) && saved.entries.lookup "all" == none do
      throw (IO.userError "Date validation rewrote stored text")
  let .text utc ← Runtime.prepareValue "before" (.text "2024-02-29")
    | throw (IO.userError "ISO before value")
  unless utc == "2024-02-29T00:00:00.000Z" &&
      (← Runtime.prepareValue "tag" (.text "1")) == .text "1" &&
      (← Runtime.prepareValue "before" (.text "13")) == .text "13" do
    throw (IO.userError "Date config coercion")
  IO.FS.withTempDir fun dir => do
    let path := dir / ".npmrc"
    let layer : Layer := { path := some path.toString, raw := some raw }
    IO.FS.writeFile path "changed\n"
    let .error _ ← (Runtime.saveConfig layer .user (Ini.encode updated)).toBaseIO |
      throw (IO.userError "overwrote changed config")
    unless (← IO.FS.readFile path) == "changed\n" do throw (IO.userError "lost a concurrent edit")
  IO.println "Config validation, mutation and stale write tests passed."

end Tests.Edit
