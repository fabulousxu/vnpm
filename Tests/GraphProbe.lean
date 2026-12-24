import Lean.Data.Json
import Vnpm.Graph.Validity
import Vnpm.Graph.Dependency

namespace Tests.GraphProbe

open Vnpm Vnpm.Graph

def flag (obj : Vnpm.Json) (key : String) := obj.get key == .bool true

def dependencies (text : String) : Lean.Json := Id.run do
  let .ok d := Vnpm.Json.parse text | return .null
  let pkg := Package.Normalize.common (d.get "pkg") true
  let scope : Scope := {
    top := !flag d "nested", inStore := flag d "store", legacyPeerDeps := flag d "legacy"
    workspaceOrder := .insertion
    workspaces := (d.get "ws").fields.map fun (name, path) => (name, path.string?.getD "") }
  match Dependency.collect pkg scope with
  | .error msg => return .str msg
  | .ok deps => return Lean.toJson <| deps.map fun dep =>
    Lean.Json.arr #[.str dep.name, .str dep.kind.label, .str dep.spec, Lean.toJson dep.accept,
      .bool dep.kind.isPeer, .bool dep.kind.isOptional]

end Tests.GraphProbe

namespace Tests.GraphProbe

open Vnpm Vnpm.Graph

def valid (text : String) : Lean.Json := Id.run do
  let .ok d := Vnpm.Json.parse text | return .null
  let o : Origin := {
    ctx := ⟨"/p/x", "/home"⟩, installLinks := flag d "install", resolved := d.text "source"
    locked := .obj [("dependencies", .obj [("dep", d.get "lock")])] }
  let c : Candidate := {
    name := "dep", version := d.text "version", realpath := d.text "path" "/p/x/sub"
    resolved := d.text "resolved", isLink := flag d "link", workspace := flag d "ws"
    saved := (d.get "saved").string? }
  let dep : Dependency := { name := "dep", spec := d.text "spec", accept := (d.get "accept").string? }
  let r := dep.validate o c
  return .arr #[.bool r.valid, Lean.toJson (r.errors.map fun (raw, e) => [raw, e.code, e.message])]

end Tests.GraphProbe
