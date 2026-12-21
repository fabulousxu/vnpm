import Lean.Data.Json
import Tests.InstallDiff
import Vnpm.Lockfile.Rebuild
import Vnpm.Lockfile.YarnTree

namespace Tests.LockTree

open Vnpm Vnpm.Graph

def build (d : Json) : Except Graph.Error Lean.Json := do
  let t ← InstallDiff.load (d.get "ideal")
  let opts := InstallDiff.options d
  let state ← Lockfile.load {
    hidden := GraphProbe.flag d "hidden",
    requested := (d.get "version").render.toNat?} {}
  let input : Lockfile.Rebuild.Input := {
    tree := t, patches := opts.patches, inert := opts.inert
    extensions := (d.get "ext").string?, moduleHash := (d.get "module").string?
    omitResolved := GraphProbe.flag d "omitResolved" }
  let rebuilt ← Lockfile.Rebuild.rebuild state input
  let yarn ← Lockfile.Yarn.fromTree t
  return Lean.toJson [Lockfile.stringify rebuilt, yarn.render]

def probe (text : String) : Lean.Json := Id.run do
  let .ok d := Json.parse text | return .null
  match build d with
  | .ok value => return value
  | .error e => return TreeProbe.error e

def run : IO Unit := do
  let a := Json.obj [("version", .str "1.0.0"), ("integrity", .str "sha1-Yg==")]
  let b := a.set "integrity" (.str "sha1-Yw==")
  let table := (Lockfile.Yarn.Table.push {} ⟨["x@1"],a⟩).merge ["x@1","x@1.0"] b
  unless table.lookup "x@1" == some a && table.lookup "x@1.0" == some b do
    throw (IO.userError "Yarn overwrote mismatched integrity")
  let .ok s := Lockfile.load {} {} | throw (IO.userError "initial lock")
  let t : Tree := {opts := {root := "/p", home := "/home"}, order := [],
                   nodes := {}, slots := {}, outgoing := {}, incoming := {}}
  unless (Lockfile.Rebuild.rebuild s {tree := t}).toOption.isNone && (Lockfile.Yarn.fromTree t).toOption.isNone do
    throw (IO.userError "empty lock tree accepted")
  IO.println "Lock rebuilding rejects missing root and splits conflicting Yarn entries."

end Tests.LockTree
