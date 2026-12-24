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

private def checkYarnOrder : IO Unit := do
  let deps := Json.obj [("z",.str "1"),("é",.str "2"),("e\u0301",.str "3")]
  let data := Json.obj [("dependencies",deps),("version",.str "1.0.0")]
  let entry : Lockfile.Yarn.Entry := ⟨["a@z","a@é","a@e\u0301"],data⟩
  let table := Lockfile.Yarn.Table.push {} entry
  let ranks : NameOrder.Table := Std.HashMap.ofList [
    ("z",⟨0,0,3⟩),("é",⟨0,0,2⟩),("e\u0301",⟨0,0,2⟩),
    ("a@z",⟨0,0,1⟩),("a@é",⟨0,0,0⟩),("a@e\u0301",⟨0,0,0⟩)]
  let expected := "a@é, a@e\u0301, a@z:\n  version \"1.0.0\"\n  dependencies:\n" ++
    "    \"é\" \"2\"\n    e\u0301 \"3\"\n    z \"1\""
  unless table.body (some ranks) == some [expected] && (table.body none).isNone do
    throw (IO.userError "Yarn member ranks or stable equivalence")
  for missing in ["z","é","a@z","a@e\u0301"] do
    unless (table.body (some (ranks.erase missing))).isNone do
      throw (IO.userError "Yarn accepted incomplete spec or member ranks")
  let first := "\"child@é\":\n  version \"2\""
  let second := "\"child@e\u0301\":\n  version \"1\""
  let keys := Lockfile.Yarn.fileNames [first,second]
  let some fileRanks := NameOrder.table? keys (.arr [.arr [.num 0,.num 0,.num 1],
      .arr [.num 0,.num 0,.num 0]]) | throw (IO.userError "Yarn weights")
  unless keys == ["child@é:\n  version 2","child@e\u0301:\n  version 1"] &&
      Lockfile.Yarn.orderFile? (some fileRanks) [first,second] == some [second,first] &&
      (Lockfile.Yarn.orderFile? (some ranks) [first,second]).isNone do
    throw (IO.userError "Yarn did not compare the complete dequoted text")
  let lines := ["a:\n  x","a:  x","a:\n y"]
  unless (Lockfile.Yarn.fileNames lines).isEmpty &&
      Lockfile.Yarn.orderFile? none lines == some ["a:\n  x","a:\n y","a:  x"] do
    throw (IO.userError "ASCII lines should stay local and sort LF before space")

def run : IO Unit := do
  checkYarnOrder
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
