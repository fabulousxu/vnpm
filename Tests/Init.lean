import Vnpm.Commands.Init

namespace Tests.Init

open Vnpm Vnpm.Package Vnpm.Package.Init

private def checkChannel : IO Unit := do
  let body := "[\"字段\",42]".toUTF8
  let header := Api.Wire.word body.size
  let .payload (.arr [.str "字段",.num 42]) := Runtime.InitChannel.unpack header body |
    throw (IO.userError "length-delimited initializer frame")
  let .closed := Runtime.InitChannel.unpack [] .empty | throw (IO.userError "initializer EOF")
  for (prefixBytes,data) in [(header.take 3,body), (header,body.extract 0 (body.size - 1)),
      (header,body ++ body), ([],body), (Api.Wire.word 1,⟨#[255]⟩), (Api.Wire.word 1,"[".toUTF8)] do
    let .invalid := Runtime.InitChannel.unpack prefixBytes data |
      throw (IO.userError "bad initializer frame accepted")
  unless Runtime.InitChannel.hostEnv [("NODE_OPTIONS","x"),("TERM","dumb"),("NODE_PATH","y"),
      ("NODE_CHANNEL_FD","2"),("NODE_DISABLE_COMPILE_CACHE","0")] ==
      [("NODE_DISABLE_COMPILE_CACHE","1"),("TERM","dumb")] do
    throw (IO.userError "init host inherited alternate Node options")

private def checkCustom : IO Unit := do
  checkChannel
  let sources := Custom.remember [] "/one.cjs" "source"
  let next := Custom.remember sources "/two.cjs" "second"
  unless next.lookup "/one.cjs" == some "source" && next.lookup "/two.cjs" == some "second" &&
      (Custom.remember next "/empty" "").lookup "/empty" == none do
    throw (IO.userError "custom init lost source or retained an empty template")
  unless Custom.mode false false false true == ⟨true,true⟩ &&
      Custom.mode false false false false == ⟨true,false⟩ &&
      Custom.mode false true false false == ⟨false,true⟩ do
    throw (IO.userError "init introduction or confirmation mode")
  let data := Json.obj [("author",.str "old"),("x",.str "prior"),("license",.str "old")]
  let input : Custom.Output := {edited := data, exported := .obj [
    ("name",.str "custom"), ("x",.null), ("enabled",.bool false), ("description",.str "")]}
  let draft := input.draft
  unless draft.text "x" == "prior" && draft.text "name" == "custom" &&
      draft.get? "enabled" == some (.bool false) do
    throw (IO.userError "custom init skipped a falsy value or used a null field")
  let .ok pkg := finish {basename := "custom"} draft true |
    throw (IO.userError "missing main should allow index.d.ts")
  let final := Custom.cleanup input.exported pkg
  unless (final.get? "author").isNone && (final.get? "license").isNone &&
      (final.get? "main").isNone && final.text "types" == "./index.d.ts" do
    throw (IO.userError "custom init inherited undeclared fields")
  let malformed := draft.set "main" (.num 42)
  unless (finish {basename := "custom"} malformed false).toOption.isNone do
    throw (IO.userError "custom init accepted an invalid entry point")
  let q := Custom.question [.str "Label",.str "one",.arr [.null,.str "two",.num 0]]
  let .ok prompt := q.render "name" .null | throw (IO.userError "custom prompt")
  unless prompt.prompt == "Label: (two) " && (prompt.validate "").toOption == some "two" &&
      q.transform == some (.num 0) do throw (IO.userError "custom prompt default or transform")
  let cfg := Config.Layers.set {} .defaults {bindings := [("k",.text "fallback")]}
  let (edited,_) := Custom.query cfg [] "set" "k" (.str "cli") (some 1)
  let (removed,_) := Custom.query cfg edited "delete" "k" (.str "cli") none
  unless (Custom.query cfg edited "get" "k" .null none).2 == .arr [.str "slot",.num 1] &&
      (Custom.query cfg removed "get" "k" .null none).2 ==
        .arr [.str "value",.str "fallback",.str "default"] do
    throw (IO.userError "custom config did not reveal the next source")

def run : IO Unit := do
  checkCustom
  -- test/lib/commands/init.js, 'classic npm init -y' and 'init-private'.
  let fs : Facts := {
    basename := "node-A   Project.js", entries := ["app.js", "main.js", "lib"],
    installed := ["tap", "mocha"], readme := "# Title\n\nOne\nTwo\n\nThree" }
  let .ok draft := template {} fs (.obj []) | throw (IO.userError "init template")
  let .ok pkg := finish fs draft true | throw (IO.userError "init normalization")
  unless pkg.text "name" == "a-project" && pkg.text "main" == "main.js" &&
      (pkg.get "scripts").text "test" == "mocha" && pkg.text "types" == "./main.d.ts" &&
      pkg.text "description" == "One Two" && (pkg.get? "private").isNone &&
      (pkg.get? "readme").isNone do throw (IO.userError "derived template")
  let cfg := Config.Layers.set {} .cli { bindings := [("init-private", .flag false)] }
  unless (privacy cfg pkg).get? "private" == some (.bool false) &&
      (privacy cfg (pkg.set "private" (.bool true))).get? "private" == some (.bool true) do
    throw (IO.userError "private config precedence")
  let .error _ := finish fs (draft.set "name" (.str ".invalid")) false |
    throw (IO.userError "invalid name accepted for init")
  IO.println "Classic init template, privacy and invalid manifest tests passed."
  let filters := ["one", "pkgs/two"]
  let cfg := Config.Layers.set {} .cli { bindings := [("allow-scripts", .text " a, b "),
    ("strict-allow-scripts", .flag true), ("workspaces-update", .flag true)] }
  unless Lifecycle.Policy.entriesAt cfg .cli == ["a", "b"] &&
      workspacePlan cfg "/app" filters == .forbidden &&
      workspacePlan {} "/app" filters == .templates false ["/app/one", "/app/pkgs/two"] do
    throw (IO.userError "workspace init preflight failed")
  let .ok registered := addWorkspace pkg "lib\\child" | throw (IO.userError "workspace registration")
  unless registered.get "workspaces" == .arr [.str "lib/child"] &&
      registered.text "name" == pkg.text "name" do throw (IO.userError "workspace append")
  IO.println "Workspace template ordering and policy preflight passed."
  let valid := ["MIT", "UNLICENSED", "SEE LICENCE IN NOTICE", "(MIT OR ISC) AND Apache-2.0",
    "GPL-2.0-only WITH Classpath-exception-2.0"]
  let invalid := ["foo", "(MIT", "MIT OR", "MIT WITH Unknown", "LicenseRef-Local"]
  unless valid.all License.valid && invalid.all (!License.valid ·) do
    throw (IO.userError "interactive SPDX validation")
  let q : Init.Prompt.Question := ⟨"name", "package name:", "app"⟩
  unless (q.validate "").toOption == some "app" && (q.validate "BAD").toOption.isNone &&
      (Init.Prompt.save? pkg none).isNone && (Init.Prompt.save? pkg (some "no")).isNone &&
      (Init.Prompt.save? pkg (some "Yes")).isSome do
    throw (IO.userError "interactive input and consent")
  IO.println "Interactive init validation, EOF and explicit answers passed."
  -- test/lib/commands/init.js 'npm init @scope@spec', 'npm init git spec', 'npm init tgz'.
  let ctx : Spec.Context := ⟨"/project", "/home/test"⟩
  for (name, expected) in [("tool", "create-tool@*"), ("@scope@next", "@scope/create@next"),
      ("@org/tool@2", "@org/create-tool@2"), ("org/tool", "org/create-tool")] do
    let .ok plan := Create.plan ctx name ["dir", "--flag"] (some false) |
      throw (IO.userError "initializer plan")
    unless plan.argv == [expected, "dir", "--flag"] && plan.initPrivate == some false do
      throw (IO.userError "initializer args or explicit privacy")
  let .error err := Create.translate ctx "local.tgz" | throw (IO.userError "unsupported initializer")
  unless err.code == "EUNSUPPORTED" do throw (IO.userError "initializer error")
  IO.println "Initializer specifications and argv passed."

end Tests.Init
