import Vnpm.Commands.Pkg

namespace Tests.Pkg

open Vnpm

def run : IO Unit := do
  let raw := "\uFEFF{\"name\":\"demo\",\"fields\":[1,2]}"
  let .ok doc := Package.decode "/example/package.json" raw |
    throw (IO.userError "manifest with BOM")
  unless doc.raw == raw && doc.content.text "name" == "demo" do
    throw (IO.userError "original package contents")
  let .error reason := Package.decode "package.json" "{\n bad}" |
    throw (IO.userError "invalid manifest parsed")
  unless reason.contains "position 3 (line 2 column 2)" do throw (IO.userError "manifest position")
  -- test/lib/commands/pkg.js "single arg", "multiple arg with only one arg existing".
  let .ok fields := Vnpm.Pkg.query doc.content ["name", "unknown"] |
    throw (IO.userError "field query")
  unless Vnpm.Pkg.text fields ["name", "unknown"] none false == "name = 'demo'\n" &&
      Vnpm.Pkg.text fields ["name"] none false == "demo\n" &&
      Vnpm.Pkg.text fields ["name"] (some "child") false == "child demo\n" do
    throw (IO.userError "single / multi-field output")
  IO.println "Manifest source, parse error and workspace query output tests passed."
  -- test/lib/commands/pkg.js "set multiple fields", "set --json", "delete nested field".
  let .ok sample := Package.decode "/x/package.json" "{\r\n\t\"tag\": \"t\"\r\n}\r\n" |
    throw (IO.userError "layout input")
  let .ok (some out) := Package.Update.plan sample (.set true false) ["a=1", "b=true"] |
    throw (IO.userError "manifest plan")
  unless out == "{\r\n\t\"tag\": \"t\",\r\n\t\"a\": 1,\r\n\t\"b\": true\r\n}\r\n" do
    throw (IO.userError "newline or indentation changed")
  let .ok none := Package.Update.plan sample .delete ["missing"] |
    throw (IO.userError "redundant write")
  for changes in [["x=1", "bad"], ["x=1", "scripts.test=false"], ["workspaces=[]"]] do
    let .error _ := Package.Update.plan sample (.set true false) changes |
      throw (IO.userError "partial change from invalid batch")
  IO.println "Package update plan, validation, no-op and formatting tests passed."
  -- test/lib/commands/pkg.js "fix".
  let .ok name := Package.Fix.fixName (.str "foo ") | throw (IO.userError "fix name")
  let .ok ver := Package.Fix.fixVersion (.str "v1.1.1") | throw (IO.userError "fix version")
  unless name == "foo" && ver == "1.1.1" && !Package.Fix.validName "node_modules" &&
      Package.Fix.validName "@team/ok" && !Package.Fix.validName "@bad/" do
    throw (IO.userError "package name or version policy")
  let .ok input := Json.parse "{\"scripts\":{\"x\":\"./node_modules/.bin/x run\",\"y\":123},\"custom\":5}" |
    throw (IO.userError "bad script fixture")
  let updated := Package.Fix.normalize input name ver
  unless updated.get "scripts" == Json.obj [("x", .str "x run")] && updated.get "custom" == Json.num 5 &&
      Package.Hosted.normalize "org/package" == "github:org/package" &&
      Package.Hosted.normalize "org/package" true == "git+https://github.com/org/package.git" do
    throw (IO.userError "package fix")
  IO.println "Package repair, script and hosted repository tests passed."

end Tests.Pkg
