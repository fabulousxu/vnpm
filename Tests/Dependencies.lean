import Lean.Data.Json
import Vnpm.Package.Dependencies
import Tests.GraphProbe

namespace Tests.Dependencies

open Vnpm Vnpm.Package Vnpm.Package.Dependencies

def edits (input : String) : Lean.Json := Id.run do
  let .ok d := Json.parse input | return .null
  let pkg := remove (d.get "pkg") ((d.get "rm").items.filterMap Json.string?)
  let specs := (d.get "add").items.filterMap fun item => do
    let [.str name, .str raw] := item.items | none
    return (name, raw)
  let out := add pkg specs (SaveType.parse? (d.text "saveType")) (GraphProbe.flag d "saveBundle")
  return Lean.Json.arr #[.str out.pkg.render, Lean.toJson (out.warnings.map fun w => ["idealTree", w])]

def ranges (input : String) : Lean.Json := Id.run do
  let .ok d := Json.parse input | return .null
  let raw := d.text "raw"
  let .ok p := Spec.resolve ⟨"/p", "/home"⟩ "pkg" raw | return .null
  return .str (savedRange (d.text "save") (d.text "installed") raw (p.type == "range"))

def run : IO Unit := do
  let pkg := Json.obj [("devDependencies", .obj [("foo", .str "2")]),
    ("dependencies", .obj [("bar", .str "1")])]
  let moved := add pkg [("foo", "1"), ("bar", "*")] (some .prod) true
  unless moved.warnings == ["Removing devDependencies.foo in favor of dependencies.foo"] &&
      moved.pkg.get "bundleDependencies" == .arr [.str "bar", .str "foo"] &&
      (moved.pkg.get "dependencies").text "bar" == "1" do
    throw (IO.userError "moving to prod, preserving existing ranges and bundling")
  let peer := (add pkg [("foo", "1")] (some .peerOptional) true).pkg
  unless infer peer "foo" == .dev && (peer.get "devDependencies").text "foo" == "1" &&
      (((peer.get "peerDependenciesMeta").get "foo").get "optional") == .bool true &&
      (peer.get? "bundleDependencies").isNone do throw (IO.userError "peer metadata and dev sync")
  unless remove peer ["foo"] == .obj [("dependencies", .obj [("bar", .str "1")])] &&
      savedRange "^" "1.2.0" "1.x <1.2.3" true == "1.x <1.2.3" do
    throw (IO.userError "remove and bounded save range")
  IO.println "Save type moves, peer metadata, bundle order, removal and range retention passed."

end Tests.Dependencies
