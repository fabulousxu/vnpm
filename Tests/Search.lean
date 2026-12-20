import Vnpm.Registry.Search
import Vnpm.Data.Terminal

namespace Tests.Search

open Vnpm Registry.Search

def run : IO Unit := do
  -- npm search.js: text search, excluded usernames, regex with and without ending slash.
  let url := endpoint {} ["A B", "", "@Pkg", "&~+"]
  unless url == "/-/v1/search?text=a+b+%40pkg+%26%7E%2B&size=20&from=0&quality=0.65&popularity=0.98&maintenance=0.5" do
    throw (IO.userError "search URL encoding")
  let a := Json.obj [("name", .str "one"), ("maintainers", .arr [.obj [("username", .str "NLF")]])]
  let b := Json.obj [("name", .str "abc"), ("keywords", .arr [.str " tool "])]
  let c := Json.obj [("name", .str "ab")]
  let .ok patterns := exclusions "nlf /^a(b|c){2}/" | throw (IO.userError "search patterns")
  let .ok second := exclusions "/tool" | throw (IO.userError "regex missing trailing slash")
  unless filter patterns [a, c, b] == [c] && filter second [a, c, b] == [a, c] &&
      (exclusions "/[a").isOk == false do throw (IO.userError "search exclusion")
  unless Terminal.strip "\x1b[31mred\x1b[0m!\x1b]8;;https://example.invalid/\x07click\x1b]8;;\x07" ==
      "red!click" do throw (IO.userError "registry terminal control sequences")
  IO.println "Registry search encoding, exclusions, regex bounds and terminal controls passed."

end Tests.Search
