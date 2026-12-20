import Vnpm.Commands.Config

namespace Tests.Edit

open Vnpm Vnpm.Config

def run : IO Unit := do
  -- test/lib/commands/config.js "config set key1 value1 key2=value2 key3".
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
  IO.FS.withTempDir fun dir => do
    let path := dir / ".npmrc"
    let layer : Layer := { path := some path.toString, raw := some raw }
    IO.FS.writeFile path "changed\n"
    let .error _ ← (Runtime.saveConfig layer .user (Ini.encode updated)).toBaseIO |
      throw (IO.userError "overwrote changed config")
    unless (← IO.FS.readFile path) == "changed\n" do throw (IO.userError "lost a concurrent edit")
  IO.println "Config validation, mutation and stale write tests passed."

end Tests.Edit
