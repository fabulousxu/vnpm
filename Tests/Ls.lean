import Vnpm.Commands.List
import Vnpm.Commands.InstalledCompletion

namespace Tests.Ls

open Vnpm Vnpm.Graph

private def pkg (name : String) (fields : Json.Fields := []) (version := "1.0.0") : Json :=
  .obj ([("name", .str name), ("version", .str version)] ++ fields)

private def treeOf (nodes : List Node) : IO Tree := do
  let .ok tree := Tree.build {root := "/prefix", home := "/home"} nodes |
    throw (IO.userError "ls fixture")
  return tree

-- test/lib/commands/ls.js: diffDepTypesNmFixture, including both versions of dog.
private def dependencyTypes : IO Tree := do
  let make := Node.create "/prefix"
  let one := Json.str "^1.0.0"
  treeOf [
    make "" (pkg "test-npm-ls" [
      ("dependencies", .obj [("prod-dep", one), ("chai", one)]),
      ("devDependencies", .obj [("dev-dep", one)]),
      ("optionalDependencies", .obj [("optional-dep", one)]),
      ("peerDependencies", .obj [("peer-dep", one)])]),
    make "node_modules/dev-dep" (pkg "dev-dep" [
      ("description", .str "A DEV dep kind of dep"), ("dependencies", .obj [("foo", one)])]),
    make "node_modules/prod-dep" (pkg "prod-dep" [
      ("description", .str "A PROD dep kind of dep"), ("dependencies", .obj [("dog", .str "^2.0.0")])]),
    make "node_modules/prod-dep/node_modules/dog"
      (pkg "dog" [("description", .str "A dep that bars")] "2.0.0"),
    make "node_modules/optional-dep" (pkg "optional-dep" [("description", .str "Maybe a dep?")]),
    make "node_modules/peer-dep" (pkg "peer-dep" [("description", .str "Peer-dep description here")]),
    make "node_modules/foo" (pkg "foo" [("dependencies", .obj [("dog", one)])]),
    make "node_modules/dog" (pkg "dog"), make "node_modules/chai" (pkg "chai")]

-- The --dev tests (#22, #74, #109) use test/fixtures/mock-npm.js to push
-- "prod" into flatOptions.omit *after* validation. check_ls.py also compares
-- the CLI outputs without the mock's injection.
private def devOnly (tree : Tree) (parseable json : Bool) (expected : String) : IO Unit := do
  let ctx : Config.Context := ⟨"/prefix", "/home", "/npm", "/bin/node", [], []⟩
  let raw := if json then ["prod", "optional", "peer"] else ["peer", "prod", "optional"]
  let flags : Config.Bindings := [
    ("all", .flag true), ("parseable", .flag parseable), ("json", .flag json)]
  let (clean, warnings) := Config.Validation.clean ctx .cli
    {bindings := (raw.reverse.map fun k => ("omit", .text k)) ++ flags}
  unless warnings == [
      "invalid config omit=\"prod\" set in command line options",
      "invalid config Must be one or more of: dev, optional, peer"] do
    throw (IO.userError s!"ls --omit=prod warnings: {repr warnings}")
  let omitted := if json then ["optional", "peer"] else ["peer", "optional"]
  let cfg := Config.Layers.set {} .cli clean
  let opts := ListCommand.options cfg [] []
  unless opts.omitted == omitted do throw (IO.userError "ls omitted types before injection")
  let opts := {opts with omitted := opts.omitted ++ ["prod"]}
  let .ok state := Listing.collect tree opts | throw (IO.userError "ls --dev traversal")
  let result := ListCommand.output cfg tree state false false
  unless result == .output expected do
    throw (IO.userError s!"ls --dev (parseable={parseable}, json={json}): {repr result}")

private def devSnapshots : IO Unit := do
  let tree ← dependencyTypes
  devOnly tree false false
    "test-npm-ls@1.0.0 /prefix\n`-- dev-dep@1.0.0\n  `-- foo@1.0.0\n    `-- dog@1.0.0\n"
  devOnly tree true false
    "/prefix\n/prefix/node_modules/dev-dep\n/prefix/node_modules/foo\n/prefix/node_modules/dog"
  devOnly tree false true r#"{
  "version": "1.0.0",
  "name": "test-npm-ls",
  "dependencies": {
    "dev-dep": {
      "version": "1.0.0",
      "overridden": false,
      "dependencies": {
        "foo": {
          "version": "1.0.0",
          "overridden": false,
          "dependencies": {
            "dog": {
              "version": "1.0.0",
              "overridden": false
            }
          }
        }
      }
    }
  }
}"#

-- ls.js #142, explain.js #1, fund.js #1, rebuild.js #7, update.js #5.
-- The JS provider returns an Array. Check the Lean candidate list before
-- shell formatting, including the undeclared package and excluding the root.
private def installedCandidates : IO Unit := do
  let make := Node.create "/prefix"
  let root := make "" (pkg "project")
  let empty ← treeOf [root]
  let project ← treeOf [root, make "node_modules/foo" (pkg "foo")]
  for name in ["ls", "explain", "fund", "rebuild", "update"] do
    let argv := ["npm", name]
    let cursor : Completion.Cursor := ⟨some (.number 2), "", "", argv, argv, false, none⟩
    unless Completion.plan cursor == .installedDeep do
      throw (IO.userError s!"{name} completion provider")
    let bound := Completion.Deep.limit cursor {}
    let global := Completion.globalSelection cursor {}
    let candidates := fun tree => Completion.Deep.combine global cursor.fragment []
      (Completion.Deep.names tree bound)
    unless candidates project == ["foo"] && candidates empty == [] &&
        cursor.output (candidates project) == .output "foo" do
      throw (IO.userError s!"{name} completion candidates")

def run : IO Unit := do
  devSnapshots
  installedCandidates

end Tests.Ls
