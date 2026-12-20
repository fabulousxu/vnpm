import Vnpm.Graph.Dependency

namespace Tests.Graph

open Vnpm Vnpm.Graph

def run : IO Unit := do
  -- workspaces/arborist/test/node.js: dependency types, peer flags and workspaces.
  let pkg := Json.obj [("dependencies", .obj [("a", .str "^1"), ("b", .str "1")]),
      ("peerDependencies", .obj [("x", .str "*"), ("z", .str "1")]),
      ("peerDependenciesMeta", .obj [("x", .obj [("optional", .bool true)])]),
      ("devDependencies", .obj [("a", .str "^2")])]
  let .ok edges := Dependency.collect pkg | throw (IO.userError "load deps")
  unless edges.map (·.name) == ["z", "x", "b", "a"] &&
      edges.map (·.kind) == [.peer, .peerOptional, .prod, .dev] &&
      edges.getLast?.map (·.spec) == some "^2" do throw (IO.userError "edge precedence")
  let .ok nested := Dependency.collect pkg {
    top := false, legacyPeerDeps := true, workspaces := [("b", "/p/b")] } |
      throw (IO.userError "nested deps")
  unless nested == [⟨"b", "file:/p/b", .workspace, none⟩, ⟨"a", "^1", .prod, none⟩] do
    throw (IO.userError "workspace ownership")
  let bad := pkg.set "acceptDependencies" (.obj [("a", .bool false)])
  let .error msg := Dependency.collect bad | throw (IO.userError "non-string accept")
  unless msg == "accept field must be a string if provided" do throw (IO.userError "accept error")
  IO.println "Declared edge kinds, workspace ownership and dependency errors passed."

end Tests.Graph
