import Vnpm.Archive.PackPlan

namespace Tests.PackPlan

open Vnpm Vnpm.Archive.PackPlan

def run : IO Unit := do
  unless select false [] == .direct ["."] false &&
      select true ["a",".","b","."] == .members ["a","b"] &&
      select true ["a"] == .direct ["a"] true do
    throw (IO.userError "workspace pack arguments")
  let defaults := Config.Layers.set {} .defaults {bindings := [("foreground-scripts",.flag false)]}
  let explicit := defaults.set .project {bindings := [("foreground-scripts",.flag false)]}
  unless (foreground defaults).flag "foreground-scripts" && !(foreground explicit).flag "foreground-scripts" do
    throw (IO.userError "pack foreground default precedence")
  let .ok raw := Json.parse "{\"name\":\"@org/p\",\"version\":\"1\",\"scripts\":{\"prepack\":\"a\"}}" |
    throw (IO.userError "pack test data")
  let pkg := Package.Normalize.withBins raw
  unless (validate pkg).isOk && !(validate raw).isOk && hook false pkg "prepack" == some (.str "a") &&
      (hook true pkg "prepack").isNone && (hook false pkg "postpack").isNone do
    throw (IO.userError "pack preflight and hooks")
  let .ok none := output true pkg | throw (IO.userError "dry run permits output")
  let .ok (some path) := output false pkg | throw (IO.userError "missing output")
  unless path.text == "org-p-1.tgz" do throw (IO.userError "wrong pack name")
  IO.println "Pack argument selection, script defaults, preflight and dry-run output passed."

end Tests.PackPlan
