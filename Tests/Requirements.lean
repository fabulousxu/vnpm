import Lean.Data.Json
import Vnpm.Resolver.Verify
import Tests.TreeProbe

namespace Tests.Requirements

open Vnpm Vnpm.Graph Vnpm.Resolver

def rows (tree : Tree) : Except Graph.Error Lean.Json := do
  let t ← Flags.calculate tree
  let result ← t.all.mapM fun n => do
    let options := [[], ["dev"], ["peer"], ["optional"], ["dev","optional"], ["peer","dev","optional"]]
    let skipped := options.map (shouldOmit t n)
    let branch ← if (t.flagsAt n.location).optional then do
        let group ← optionalSet t {} n.location
        pure (Lean.toJson (group.toList.mergeSort (· ≤ ·)))
      else pure Lean.Json.null
    return Lean.Json.arr #[.str n.location, Lean.toJson (depth t n), Lean.toJson ((top? t n).map (·.location)),
      Lean.toJson skipped, branch]
  return Lean.toJson result

def check (text : String) : Lean.Json := Id.run do
  let .ok d := Json.parse text | return .null
  match (TreeProbe.assemble d).bind rows with
  | .error e => return TreeProbe.error e
  | .ok result => return result

def run : IO Unit := do
  let s : Settings := {
    host := ⟨"linux", "x64", "glibc"⟩, target := ⟨"darwin", "arm64", ""⟩,
    node := "v24.0.0", npm := "12.0.0"}
  let opts : Graph.Options := {root := "/p", home := "/h"}
  let node := Node.create "/p"
  let root := node "" (.obj [("dependencies", .obj [("p", .str "^1")]),
    ("optionalDependencies", .obj [("a", .str "1")])])
  let manifest := fun name v => Json.obj [("name", .str name), ("version", .str v)]
  let child := node "node_modules/a" (((manifest "a" "1.0.0").set "os" (.str "linux")).set
    "dependencies" (.obj [("b", .str "*"), ("p", .str "*")]))
  let shared := node "node_modules/p" (manifest "p" "1.0.0")
  let leaf := node "node_modules/b" (manifest "b" "1.1.0")
  let .ok t := (Tree.build opts [root,child,shared,leaf]).bind Flags.calculate |
    throw (IO.userError "optional branch")
  let .ok report := checkPackages t s [] | throw (IO.userError "unexpected platform failure")
  unless report.inert.contains child.location && report.inert.contains leaf.location &&
      !report.inert.contains shared.location do throw (IO.userError "optional isolation")
  let .ok accepted := Verify.check ⟨t, s, report.inert, []⟩ | throw (IO.userError "expected live tree")
  unless accepted.exceptions.length == 3 do throw (IO.userError "exception accounting")
  let stale := {shared with pkg := manifest "p" "2.0.0"}
  let wrong := {t with nodes := t.nodes.insert stale.location stale, appendState := none}
  unless !(Verify.check ⟨wrong, s, report.inert, []⟩).isOk do
    throw (IO.userError "accepted stale validity after manifest substitution")
  let .ok missing := (Tree.build opts [root]).bind Flags.calculate | throw (IO.userError "root")
  let .error bad := Verify.check ⟨missing, s, {}, []⟩ | throw (IO.userError "missing required edge")
  unless bad.dependency.name == "p" do throw (IO.userError "required witness")
  IO.println "Optional branch closure, shared users, stale edge status and mandatory resolution passed."

end Tests.Requirements
