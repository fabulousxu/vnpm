import Vnpm.Proofs.ExternalInit

namespace Tests.ExternalInit

open Vnpm Config Package.Init.External

def run : IO Unit := do
  let cfg := Layers.set {} .cli {bindings := [("workspace",.text "new/two"),("workspace",.text "new/one"),
    ("include-workspace-root",.flag true),("init-private",.flag false),("call",.text "echo"),
    ("packages",.text "tool"),("package",.text "other")]}
  unless scope cfg "/project" == .members true ["/project/new/one","/project/new/two"] &&
      scope {} "/project" == .current &&
      scope (Layers.set {} .cli {bindings := [("workspaces",.flag true)]}) "/project" == .members false [] do
    throw (IO.userError "external initializer scope or ordering")
  let ctx : Package.Spec.Context := ⟨"/project","/home"⟩
  let .ok req := request ctx cfg "@org/example" ["--flag","value"] |
    throw (IO.userError "initializer request")
  unless req.initializer.argv == ["@org/create-example@*","--flag","value"] &&
      req.initializer.initPrivate == some false && req.packages == ["tool"] && req.call == "echo" &&
      (request ctx {} "file:./a" []).toOption.isNone && (privacy {}).isNone do
    throw (IO.userError "initializer name, arguments, privacy or rejection")
  IO.println "External initializer scope, package options and requested paths passed."

end Tests.ExternalInit
