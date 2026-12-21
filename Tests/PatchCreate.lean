import Lean.Data.Json
import Vnpm.Patch.Create

namespace Tests.PatchCreate

open Vnpm Vnpm.Patch.Create

def table (value : Json) : Files :=
  Std.HashMap.ofList (value.fields.map fun (k,v) => (k,v.string?.getD ""))

def probe (text : String) : Lean.Json := Id.run do
  let .ok d := Json.parse text | return .null
  let a := table (d.get "a")
  let b := table (d.get "b")
  let .ok diff := serialize a b | return .null
  return Lean.Json.mkObj [("diff",.str diff),("valid",.bool (generate a b).isOk),
    ("packageJsonChanged",.bool (a["package.json"]? != b["package.json"]?))]

def run : IO Unit := do
  let a : Files := .ofList [("a","x\n"),("package.json","before"),("b","removed\n")]
  let b : Files := .ofList [("a","y\t\n"),("package.json","after"),("c","created"),
    ("node_modules/p/a","no"),("a/sub/.git/config","nothing"),(marker,"none")]
  let .ok result := generate a b | throw (IO.userError "patch generation did not replay")
  unless result.manifestChanged && result.diff.contains "+y\t\n" && result.diff.contains "+++ /dev/null\t\n" &&
      result.diff.contains "--- /dev/null\t\n" && paths a b == ["a","b","c"] do
    throw (IO.userError "patch generation metadata or tab handling")
  if valid a b (result.diff.replace "+y" "+z") || valid a b (result.diff.replace "b/a" "b/elsewhere") ||
      valid a b (result.diff ++ result.diff) then throw (IO.userError "corrupt patch replay accepted")
  IO.println "Patch creation, metadata exclusion and exact replay tests passed."

end Tests.PatchCreate
