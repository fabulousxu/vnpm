import Vnpm.Commands.Outdated

namespace Tests.Outdated

open Vnpm Graph.Outdated Registry.ReleasePolicy

def run : IO Unit := do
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
