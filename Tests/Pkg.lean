import Vnpm.Commands.Pkg
import Vnpm.Data.StringKeys

namespace Tests.Pkg

open Vnpm

private def checkPeerEdits : IO Unit := do
  let prod : Json.Fields := [("x",.str "old"),("10",.str "a"),("q",.str "old"),
    ("2",.str "b"),("gone",.str "old"),("removed",.str "keep")]
  let peers : Json.Fields := [("10",.str "first"),("q",.str "first"),("x",.str "first"),
    ("2",.str "second"),("removed",.str "delete"),("extra",.str "no")]
  let before : Json.Fields := [("dependencies",.obj [("removed",.str "keep"),("x",.str "old")]),
    ("peerDependencies",.obj [("q",.str "old"),("x",.str "next"),("2",.str "c"),
      ("10",.str "d"),("extra",.str "extra"),("q",.str "last")]),("version",.str "1")]
  let after := Package.DependencyGroups.restore prod peers before
  unless Package.DependencyGroups.group after "dependencies" ==
      [("2",.str "c"),("10",.str "d"),("removed",.str "keep"),("x",.str "next"),("q",.str "last")] &&
      after.lookup "version" == some (.str "1") &&
      after.lookup "peerDependencies" == before.lookup "peerDependencies" do
    throw (IO.userError "retained peer values or key positions changed")
  unless Package.DependencyGroups.restore prod [] before == before &&
      Package.DependencyGroups.restore [] peers before == before &&
      Package.DependencyGroups.restore prod peers [] == [] do
    throw (IO.userError "empty peer match created a group")
  let opt : Json.Fields := [("q",.null),("2",.str ""),("gone",.null)]
  unless Package.DependencyGroups.withoutOptional opt prod ==
      [("x",.str "old"),("10",.str "a"),("removed",.str "keep")] do
    throw (IO.userError "optional names must shadow regardless of value")

def run : IO Unit := do
  checkPeerEdits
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
  -- Sparse workspaces are validated before serialization. Script and
  -- dependency entries enumerate only assigned keys.
  let .ok sparse := Package.decode "/x/package.json" r#"{"name":"p"}"# |
    throw (IO.userError "sparse fixture")
  let .ok (some text) := Package.Update.plan sparse (.set false false)
      ["scripts[2]=build", "workspaces[1]=pkg/*", "dependencies[3]=x"] |
    throw (IO.userError "sparse package update")
  unless text == r#"{"name":"p","scripts":{"2":"build"},"workspaces":[null,"pkg/*"],"dependencies":{"3":"x"}}"# do
    throw (IO.userError s!"wrong sparse package {text}")
  for (field, code) in [("scripts", "ESCRIPTSINVALID"), ("workspaces", "EWORKSPACESINVALID")] do
    let .error err := Package.Update.plan sparse (.set true false)
        ["x=true", field ++ "[1]=null"] | throw (IO.userError "explicit null was skipped")
    unless err.code == code do throw (IO.userError s!"wrong explicit null error in {field}")
  -- @npmcli/package-json/lib/update-dependencies.js sorts each group
  -- after all edits. A rank reply cannot supply values or new names.
  let .ok letters := Package.decode "/x/package.json"
    "{\"dependencies\":{\"A\":\"first\",\"a\":\"second\",\"a-\":\"x\",\"a_\":\"y\"}}" |
    throw (IO.userError "dependency ordering fixture")
  let .ok (some sorted) := Package.Update.plan letters .delete ["unused"] |
    throw (IO.userError "ASCII dependency order not applied")
  unless sorted == "{\"dependencies\":{\"a\":\"second\",\"A\":\"first\",\"a_\":\"y\",\"a-\":\"x\"}}" do
    throw (IO.userError "ASCII ordering or values changed")
  let names := ["z", "é", "e\u0301"]
  for initial in [[],[""],names,["10","2","A","a","", "x\u0000y"]] do
    let items := initial ++ initial.reverse ++ names ++ initial
    unless StringKeys.distinct items == items.eraseDups do
      throw (IO.userError "changed key order or spelling during deduplication")
  let large := (List.range 32768).map (fun i => "prefix-" ++ toString i)
  unless StringKeys.distinct (large ++ large.reverse ++ large) == large do
    throw (IO.userError "large distinct key order changed")
  let primary := Json.arr [.num 0,.num 0,.num 0]
  let later := Json.arr [.num 0,.num 0,.num 1]
  for bad in [Json.null, .arr [primary], .arr [primary,later,primary,primary],
      .arr [primary,later,.arr [.num 0,.num 0,.num 3]],
      .arr [primary,later,.arr [.num 0,.num 1,.num 0]]] do
    unless (NameOrder.table? names bad).isNone do throw (IO.userError "invalid name ranks accepted")
  let some ranked := NameOrder.table? names (.arr [later,primary,primary]) |
    throw (IO.userError "equivalent names in ranking")
  let op := Package.Update.Operation.set true false
  let args := ["dependencies={\"z\":\"z\",\"é\":\"composed\",\"e\\u0301\":\"decomposed\"}"]
  let .ok (some changed) := Package.Update.plan sample op args (some ranked) |
    throw (IO.userError "new group was not included when ordering names")
  unless changed.contains "\"é\": \"composed\",\r\n\t\t\"e\u0301\": \"decomposed\",\r\n\t\t\"z\": \"z\"" do
    throw (IO.userError "equivalent names lost insertion order")
  let .error _ := Package.Update.plan sample op args |
    throw (IO.userError "missing Unicode ranks accepted")
  let .error _ := Package.Update.plan sample op (args ++ ["dependencies.more=1"]) (some ranked) |
    throw (IO.userError "incomplete ranks accepted after the last edit")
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
