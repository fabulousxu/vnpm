import Lean.Data.Json
import Vnpm.Commands.Outdated

namespace Tests.Outdated

open Vnpm Graph.Outdated Registry.ReleasePolicy

/-- test/lib/commands/outdated.js injects omit into the already loaded
    configuration. The CLI rejects prod before reaching this point. -/
def probe (s : String) : Lean.Json := Id.run do
  let .ok (.arr [.obj packages, documents, .arr skipped]) := Json.parse s | return .null
  let nodes := packages.map fun (loc,pkg) => Graph.Node.create "/prefix" loc pkg
  let .ok tree := Graph.Actual.build {root := "/prefix", home := "/home"} nodes .null | return .null
  let bindings := (skipped.filterMap Json.string?).reverse.map fun k => ("omit", Config.Value.text k)
  let cfg := Config.Layers.set {} .cli {bindings := ("color", .text "always") :: bindings}
  let .ok items := collect tree cfg [] [] | return .null
  let mut rows := []
  for item in items do
    let some doc := documents.get? item.display | return .null
    if doc == .null then continue  -- explicit E404 in the fixture
    let opts := options cfg (doc.text "name") 0 ""
    let .ok row := compareVersions item doc opts | return .null
    if let some r := row then rows := r :: rows
  let result := OutdatedCommand.render cfg (sorted rows.reverse) ""
  return .arr #[Lean.toJson (items.map (·.display)), Lean.toJson result.exitCode.toNat,
    .str result.stdout, .str result.stderr]

private def omitTypes : IO Unit := do
  let make := Graph.Node.create "/prefix"
  let nodes := [
    make "" (.obj [("name", .str "delta"),
      ("dependencies", .obj [("present", .str "*"), ("missing", .str "*")]),
      ("peerDependencies", .obj [("peer", .str "*")]),
      ("devDependencies", .obj [("dev", .str "*")])]),
    make "node_modules/present" (.obj [("name", .str "present"), ("version", .str "1.0.0")]),
    make "node_modules/peer" (.obj [("name", .str "peer"), ("version", .str "1.0.0")]),
    make "node_modules/dev" (.obj [("name", .str "dev"), ("version", .str "1.0.0")])]
  let .ok tree := Graph.Actual.build {root := "/prefix", home := "/home"} nodes .null |
    throw (IO.userError "outdated fixture")
  let ctx : Config.Context := ⟨"/prefix", "/home", "/npm", "/bin/node", [], []⟩
  let raw : Config.Layer := {bindings := [("omit", .text "prod")]}
  let (clean, warnings) := Config.Validation.clean ctx .cli raw
  unless warnings == ["invalid config omit=\"prod\" set in command line options",
      "invalid config Must be one or more of: dev, optional, peer"] do
    throw (IO.userError "outdated CLI must reject --omit=prod")
  for (layer, expected) in [(clean, ["dev","missing","peer","present"]),
      (raw, ["dev","peer","present"]),
      ({bindings := [("omit", .text "peer"), ("omit", .text "dev")]}, ["missing","present"])] do
    let .ok items := collect tree (Config.Layers.set {} .cli layer) [] [] |
      throw (IO.userError "outdated omit traversal")
    unless (items.map (·.display)).mergeSort == expected do
      throw (IO.userError s!"outdated omit expected {repr expected}, got {repr (items.map (·.display))}")

def run : IO Unit := do
  omitTypes
  -- npm test/lib/commands/outdated.js: min-release-age-exclude and aliases.
  let project := Config.Layers.set {} .project {bindings := [("before", .text "1970-01-01")]}
  let cli := project.set .cli {bindings := [("min-release-age", .number 1)]}
  let both := cli.set .cli {bindings := [("min-release-age", .number 2), ("before", .text "1970-01-03")]}
  unless cutoff project 3 == some 0 && cutoff cli 90000000 == some 3600000 &&
      cutoff both 0 == some 172800000 do throw (IO.userError "publication filter precedence")
  let exempted := both.set .env {bindings := [("min-release-age-exclude", .text "@org/*, other")]}
  unless (options exempted "@org/p" 0 "").before.isNone &&
      (options exempted "alias" 0 "").before == some 172800000 &&
      !exempt "p" ["!q", "#p", "@(p)", "./*", "/*", "\\*"] &&
      !exempt "@org/p" ["*"] && exempt "@org/p" ["**"] &&
      !exempt "p" ["p/**", "*/**", "**/p/**", "p/**/**"] &&
      !exempt "@org/p" ["@org/p/**", "**/p/**"] &&
      exempt "@org/p" ["@org/**"] && exempt "@org/p" ["@org/**/p"] do
    throw (IO.userError "release exclusions apply to the resolved package name")
  unless reportable none "1" "1" && reportable (some "1") "1" "2" &&
      reportable (some "2") "1" "1" && !(reportable (some "2") "2" "2") do
    throw (IO.userError "report missing or outdated versions")
  unless OutdatedCommand.width "\x1b[34mx😀\x1b[39m" == 3 do
    throw (IO.userError "ignore ANSI escapes in table widths")
  IO.println "Outdated versions, cutoff precedence, scoped exemptions and table widths passed."

end Tests.Outdated
