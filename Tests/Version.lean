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

  -- libnpmversion/test/version.js "no current version" and "same version, not allowed".
  let .ok version := Package.Bump.currentVersion (.obj []) |
    throw (IO.userError "missing version")
  let .ok result := Package.Bump.choose version "minor" "" false |
    throw (IO.userError "could not bump minor")
  unless result.current == "0.0.0" && result.next == "0.1.0" &&
      (Package.Bump.choose "v1.0.1" "1.0.1+build" "" false).toOption.isNone do
    throw (IO.userError "current version or same version")
  let .ok lock := Json.parse "{\"packages\":{\"\":{\"name\":\"test\"},\"foo\":{}},\"_id\":\"x\"}" |
    throw (IO.userError "lock fixture")
  let changed := Package.Bump.lockfile lock result.next
  unless changed.render ==
      "{\"packages\":{\"\":{\"name\":\"test\",\"version\":\"0.1.0\"},\"foo\":{}},\"version\":\"0.1.0\"}" do
    throw (IO.userError "lock metadata")
  IO.println "Version change and lock update tests passed."

  -- libnpmversion/test/{retrieve-tag,commit,tag,enforce-clean}.js
  unless SemVer.tagVersion "Release-1.2.3-pre.1 candidate" == some "1.2.3-pre.1" &&
      SemVer.tagVersion "not a version" == none do
    throw (IO.userError "Git tag coercion")
  let git : Package.GitPlan.Options := ⟨true, false, false, true, true, true, "a %s b %s", "rel-"⟩
  unless Package.GitPlan.arguments git "/p" "1.2.3" .commit ==
        ["commit", "-n", "--allow-empty", "-S", "-m", "a 1.2.3 b 1.2.3"] &&
      Package.GitPlan.arguments git "/p" "1.2.3" .tag ==
        ["tag", "-sfm", "a 1.2.3 b 1.2.3", "rel-1.2.3"] &&
      (Package.GitPlan.check git .dirty).toOption.isNone do
    throw (IO.userError "Git command options or dirty tree")
  IO.println "Git tag and commit plan tests passed."

end Tests.Version
