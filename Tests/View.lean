import Vnpm.Registry.View
import Vnpm.Data.Display

namespace Tests.View

open Vnpm Vnpm.Registry.View

def run : IO Unit := do
  -- test/lib/commands/view.js: ranges, ordering, readme and array-valued fields.
  let .ok pkg := Json.parse ("{\"_id\":\"p\",\"dist-tags\":{\"latest\":\"1.1.0\"},\"versions\":{" ++
      "\"1.1.0\":{\"version\":\"1.1.0\",\"readme\":\"inner\",\"x\":[]}," ++
      "\"bogus\":{},\"1.0.0\":{\"version\":\"1.0.0\"}},\"readme\":\"outer\"}") |
    throw (IO.userError "invalid view input")
  let .ok selected := prepare pkg "1" "latest" true | throw (IO.userError "select 1")
  unless (selected.root.get "versions").items == [.str "1.0.0", .str "1.1.0"] &&
      selected.releases.map Prod.fst == ["1.1.0", "1.0.0"] do throw (IO.userError "view order")
  let .ok readme := project selected ["readme"] true | throw (IO.userError "project readme")
  let .ok empty := project selected ["x.name"] true | throw (IO.userError "project empty array")
  let .ok missing := project selected ["missing"] true | throw (IO.userError "missing")
  unless jsonResult readme == some (.arr [.str "outer", .str "outer"]) &&
      jsonResult empty == some (.arr [.obj []]) && jsonResult missing == none do
    throw (IO.userError "view projection shapes")
  let .error e := prepare pkg "2" "latest" false | throw (IO.userError "absent range")
  unless e.id == "p@2" && Display.bytes 1150 == "1.1 kB" && Display.bytes 999950 == "1.0 MB" do
    throw (IO.userError "range diagnostic or size rounding")
  IO.println "Registry view, version ordering, array projections, README and display checks passed."

end Tests.View
