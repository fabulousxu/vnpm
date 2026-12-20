import Vnpm.Archive.Bundles

namespace Tests.Bundles

open Vnpm Vnpm.Graph Vnpm.Archive

def run : IO Unit := do
  -- npm-packlist gatherBundles: optional deps and hoisted cycles are
  -- included. Missing, unlisted, peer-only and dev-only slots are not.
  let pkg := fun (name : String) (deps : List String) => Json.obj [
    ("name", .str name), ("version", .str "1.0.0"),
    ("dependencies", .obj (deps.map (fun k => (k, .str "*"))))]
  let root := (((pkg "root" ["a","c"]).set "bundleDependencies"
    (.arr (["a","dev","peer","absent"].map Json.str))).set "devDependencies"
    (.obj [("dev", .str "*")])).set "peerDependencies" (.obj [("peer", .str "*")])
  let create := Node.create "/p"
  let slot := fun name => "node_modules/" ++ name
  let nodes := [create "" root,
    create (slot "a") ((pkg "a" []).set "optionalDependencies" (.obj [("b", .str "*")])),
    create (slot "b") (pkg "b" ["a"])] ++
      ["c","dev","peer"].map (fun k => create (slot k) (pkg k []))
  let .ok tree := Tree.build {root := "/p", home := "/home"} nodes |
    throw (IO.userError "bundle tree")
  let .ok selected := Bundles.plan tree | throw (IO.userError "bundle traversal failed")
  unless selected.map (·.location) == [slot "a", slot "b"] &&
      (Bundles.directory (Node.create "/p" (slot "a") .null (some "packages/a"))).toOption == some "packages/a" &&
      !(Bundles.directory (Node.create "/p" (slot "a") .null (some "../a"))).isOk &&
      !(Bundles.path (slot "a") "../leak").isOk && !(Bundles.path (slot "a") ".npmrc").isOk do
    throw (IO.userError "invalid bundled dependency or file")
  IO.println "Bundle traversal, hoisting, cycles and path rejection passed."

end Tests.Bundles
