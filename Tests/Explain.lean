import Vnpm.Graph.Explain

namespace Tests.Explain

open Vnpm Graph Graph.Explain

def run : IO Unit := do
  -- test/lib/commands/explain.js: absolute path, name + range, extraneous packages.
  let a := "node_modules/a"
  let b := "node_modules/b"
  let mk := fun name dep => Json.obj [("name", .str name), ("version", .str "1.0.0"),
    ("dependencies", .obj [(dep, .str "1")])]
  let root := (mk "root" "a").set "bundleDependencies" (.arr [.str "a"])
  let nodes := [Node.create "/proj" "" root, Node.create "/proj" a (mk "a" "b"),
                Node.create "/proj" b (mk "b" "a")]
  let .ok tree := Tree.build {root := "/proj", home := "/home"} nodes |
    throw (IO.userError "explain fixture graph")
  unless selected tree "/elsewhere" ["/proj/node_modules/a", "a", "b@1", "a@2"] {} == [a, b] &&
      (selected tree "/proj" ["b@1"] (.ofList [a])).isEmpty do
    throw (IO.userError "explain paths, range and filter")
  unless Bundle.bundler tree b == some "" && Bundle.bundler tree "" == none do
    throw (IO.userError "deduplicated dependencies of bundled nodes")
  let .ok [item] := explain tree [a] | throw (IO.userError "explain cyclic graph")
  let some edge := (item.get "dependents").items[1]? | throw (IO.userError "explain reverse edge")
  let some back := ((edge.get "from").get "dependents").items.head? | throw (IO.userError "explain nested edge")
  unless back.get "from" == .obj [("name", .str "a"), ("version", .str "1.0.0")] do
    throw (IO.userError "cycle must stop on a manifest-only leaf")
  IO.println "Dependency explanation lookup, workspace filter, bundling and cycles passed."

end Tests.Explain
