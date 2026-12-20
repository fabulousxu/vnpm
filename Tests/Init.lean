import Vnpm.Commands.Init

namespace Tests.Init

open Vnpm Vnpm.Package Vnpm.Package.Init

def run : IO Unit := do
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
