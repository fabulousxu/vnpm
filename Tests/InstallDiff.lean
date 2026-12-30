import Lean.Data.Json
import Tests.TreeProbe
import Vnpm.Install.Output

namespace Tests.InstallDiff

open Vnpm Vnpm.Graph Vnpm.Install

def strings (d : Json) (key : String) := (d.get key).items.filterMap Json.string?

def load (d : Json) : Except Graph.Error Tree := do
  let t ← TreeProbe.assemble d
  Flags.calculate {t with lock := Std.HashMap.ofList (d.get "nodes").fields, appendState := none}

def options (d : Json) : Diff.Options := Id.run do
  let mut p : Resolver.Patches.Plan := {}
  for (loc, pkg) in ((d.get "ideal").get "nodes").fields do
    if let some raw := pkg.get? "patched" then
      let patch := Resolver.Patches.Patch.mk (raw.text "path") (raw.text "integrity") ByteArray.empty
      p := {p with byLocation := p.byLocation.insert loc patch}
    if pkg.get "patchRemoved" == .bool true then p := {p with removed := p.removed.insert loc}
  return {
    inert := .ofList (strings d "inert"), missingBins := .ofList (strings d "missing")
    omitted := strings d "omit", filterNodes := strings d "filter", patches := p }

def probe (text : String) : Lean.Json := Id.run do
  let .ok d := Json.parse text | return .null
  let .ok a := load (d.get "actual") | return .null
  let .ok i := load (d.get "ideal") | return .null
  let .ok r := Diff.calculate a i (options d) | return .null
  let changes := r.changes.map fun c => [c.edit.action.label, c.edit.node.location, c.parent]
  return .arr #[Lean.toJson changes, Lean.toJson r.unchanged, Lean.toJson r.removed, Lean.toJson r.leaves]

-- @npmcli/arborist diff.js and the two same-version distribution variants.
private def replacements : IO Unit := do
  let path := "node_modules/pkg"
  let graph := fun (archive metadata : String) =>
    load (.obj [("nodes",.obj [
      ("",.obj [("dependencies",.obj [("pkg",.str "1.0.0")])]),
      (path,.obj [("name",.str "pkg"),("version",.str "1.0.0"),
        ("resolved",.str archive),("integrity",.str metadata)])])])
  let .ok old := graph "file:a.tgz" "sha512-YQ==" | throw (IO.userError "installed fixture")
  for (archive,metadata,missing,changed) in [
      ("file:a.tgz","sha512-YQ==",false,false),
      ("file:b.tgz","sha512-YQ==",false,false),
      ("file:a.tgz","sha512-YQ==",true,true),
      ("file:a.tgz","sha512-Yg==",false,true),
      ("file:b.tgz","sha512-Yg==",false,true)] do
    let .ok target := graph archive metadata | throw (IO.userError "desired fixture")
    let bins : Locations := if missing then .ofList [path] else {}
    let .ok plan := Diff.calculate old target {missingBins := bins} |
      throw (IO.userError "same-version plan")
    let edits := plan.changes.map fun c => (c.edit.action,c.edit.node.location,c.parent)
    unless plan.removed.isEmpty && edits == (if changed then #[(.change,path,"")] else #[]) &&
        plan.unchanged == (if changed then #[] else #[path]) &&
        plan.leaves == (if changed then #[path] else #[""]) do
      throw (IO.userError s!"same-version switch {archive} {metadata} {missing}")

def run : IO Unit := do
  replacements
  let empty : Output.Summary := {}
  let change := {empty with add := #[.null], remove := #[.null,.null], change := #[.null], funding := 2}
  unless empty.message 0 == "\nup to date in 0ms\n" &&
      change.message 1500 == "\nadded 1 package, removed 2 packages, and changed 1 package in 2s\n" &&
      Output.funding change true == "" do throw (IO.userError "incorrect install summary")
  let a : Identity := ⟨"1.0.0", "https://registry.invalid/p", "sha1-YQ==", none⟩
  let b := {a with integrity := "sha1-YQ== sha512-Yg=="}
  unless action (some a) (some b) false false false true == none &&
      action (some a) (some b) false false true true == some .change &&
      action (some a) (some b) false false false false == some .change &&
      action none (some b) false true false false == none &&
      action (some a) none false true false false == some .remove do
    throw (IO.userError "wrong diff action")
  let old := Graph.Node.create "/p" "node_modules/host" (.obj [("name",.str "host")])
  let next := {old with pkg := .obj [("name",.str "plain")]}
  unless Diff.renamedArchive old next && Diff.renamedArchive next old &&
      !Diff.renamedArchive old old && !Diff.renamedArchive {old with link := some "host"} next &&
      !Diff.renamedArchive {old with pkg := .null} next && !Diff.renamedArchive old {next with integrity := "sri"} do
    throw (IO.userError "reify: missing alias target in archive identity")
  IO.println "Reify diff digest, removal, missing bins and bundled nodes passed."

def output (text : String) : Lean.Json := Id.run do
  let .ok d := Json.parse text | return .null
  let .ok a := load (d.get "actual") | return .null
  let .ok i := load (d.get "ideal") | return .null
  let .ok plan := Diff.calculate a i (options d) | return .null
  let .ok summary := Output.summarize plan i false | return .null
  let cfg := Config.Layers.set {} .cli {bindings := [("json", .flag (GraphProbe.flag d "json"))]}
  return .str (Output.display cfg plan summary ((d.get "ms").render.toNat?.getD 0) true)

end Tests.InstallDiff
