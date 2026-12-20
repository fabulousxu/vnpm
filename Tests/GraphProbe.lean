import Vnpm.Graph.Dependency

namespace Tests.GraphProbe

open Vnpm Vnpm.Graph

def flag (obj : Vnpm.Json) (key : String) := obj.get key == .bool true

def dependencies (text : String) : Lean.Json := Id.run do
  let .ok d := Vnpm.Json.parse text | return .null
  let pkg := Package.Normalize.common (d.get "pkg") true
  let scope : Scope := {
    top := !flag d "nested", inStore := flag d "store", legacyPeerDeps := flag d "legacy"
    workspaces := (d.get "ws").fields.map fun (name, path) => (name, path.string?.getD "") }
  match Dependency.collect pkg scope with
  | .error msg => return .str msg
  | .ok deps => return Lean.toJson <| deps.map fun dep =>
    Lean.Json.arr #[.str dep.name, .str dep.kind.label, .str dep.spec, Lean.toJson dep.accept,
      .bool dep.kind.isPeer, .bool dep.kind.isOptional]

end Tests.GraphProbe
