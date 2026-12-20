import Vnpm.Commands.Query
import Vnpm.Graph.Query.Evaluate

namespace Tests.Selector

open Vnpm Graph Graph.Query

def run : IO Unit := do
  -- workspaces/arborist/test/query-selector-all.js: recursive trees, nested :has, :attr and :semver.
  let pkg := Json.obj [("name", .str "a"), ("version", .str "1.1.0"), ("dependencies", .obj [("a", .str "*")]),
    ("authors", .arr [.obj [("name", .str "A, B")]]), ("engines", .obj [("node", .str ">=18")])]
  let root := Json.obj [("dependencies", .obj [("a", .str "1"), ("missing", .str "^2")])]
  let a := "node_modules/a"
  let .ok tree := Tree.build {root := "/p", home := "/home"}
      [Node.create "/p" "" root, Node.create "/p" a pkg] | throw (IO.userError "query graph")
  let ctx := context tree
  for q in ["#a > #a", ":root > :has(> #a)", "#a #a", "[name=a], #a",
            ":attr(authors,:attr([name=\"a, b\" i]))", ":semver(19.0.0,:attr(engines,[node]))"] do
    let .ok [loc] := select ctx "" q | throw (IO.userError ("no unique match for " ++ q))
    unless loc == a do throw (IO.userError ("unexpected result for " ++ q))
  let .ok [loc] := select ctx "" ":missing" | throw (IO.userError "missing selector")
  unless synthetic loc && !tree.nodes.contains loc do throw (IO.userError "missing node identity")
  let .error err := select ctx "" ".no-such-kind" | throw (IO.userError "unknown dependency type")
  unless err.code == "EQUERYNODEPTYPE" do throw (IO.userError "incorrect selector error")
  -- test/lib/commands/query.js: store ranking, duplicate target and expectations.
  let target := "node_modules/.store/a/node_modules/a"
  let canonical := Node.create "/p" target pkg
  let top := Node.create "/p" a pkg (some target)
  let internal := Node.create "/p" "node_modules/.store/b/node_modules/a" pkg (some target)
  let result := [internal, canonical, top, canonical].foldl Response.add {}
  unless result.rows.toList.map (·.location) == [a] &&
      QueryCommand.expectResults true 0 == some "Expected results, got 0" &&
      (QueryCommand.expectResults false 0).isNone do
    throw (IO.userError "query physical deduplication or result count")
  let .ok _ 2 := selectWithWarnings ctx "" ":has(:semver())" 0 |
    throw (IO.userError "per-node deprecated selector warnings")
  IO.println "Local graph selectors, cycles, attributes and missing nodes passed."

end Tests.Selector
