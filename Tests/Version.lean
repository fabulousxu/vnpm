import Vnpm.Commands.Version

namespace Tests.Version

open Vnpm VersionCommand

private def pkg (name version : String) : Json :=
  .obj [("name", .str name), ("version", .str version)]

def run : IO Unit := do
  -- test/lib/commands/version.js, including the mocked process.versions.
  let node := [("node", Json.str "1.0.0")]
  let packages := [pkg "a" "0.1.0", .obj [("name", .str "b")], pkg "root" "1.0.0"]
  let out := Json.object (report packages node)
  unless Inspect.value (some out) ==
      "{ a: '0.1.0', root: '1.0.0', npm: '" ++ CLI.npmVersion ++ "', node: '1.0.0' }" do
    throw (IO.userError "workspace version order or omission")
  unless report [pkg "npm" "0", pkg "node" "0", pkg "__proto__" "x"] node ==
      [("npm", .str CLI.npmVersion), ("node", .str "1.0.0")] do
    throw (IO.userError "runtime precedence")
  IO.println "Package, workspace and runtime version reporting passed."

end Tests.Version
