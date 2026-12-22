import Vnpm.Proofs.ApiExecJob
import Vnpm.Proofs.ApiBroker

namespace Tests.ApiExecJob

open Vnpm Vnpm.Api Vnpm.Api.ExecJob

def run : IO Unit := do
  unless operation "exec.ideal" == some .ideal && operation "exec.reify" == some .reify &&
      ["","reify","exec.reify ","exec.REIFY","exec.ideal.reify"].all (operation · |>.isNone) do
    throw (IO.userError "unexpected cache operation")
  let url := "https://registry.invalid/@s/x/-/p.tgz?q=@s/y"
  let scope := fun k id => Broker.scope {
    url, headers := [("pacote-req-type",k),("pacote-pkg-id",id)],packageId := url }
  unless scope "tarball" ("remote:@s/x@" ++ url) == some "@s" &&
      scope "packument" "registry:@s/x" == some "@s" &&
      scope "tarball" ("registry:@s/x@" ++ url) == some "@s" &&
      (scope "tarball" ("remote:" ++ url)).isNone &&
      (scope "tarball" "remote:@s/x@https://other.invalid/").isNone &&
      (scope "packument" "registry:@s/..").isNone &&
      (scope "unknown" "registry:@s/x").isNone do
    throw (IO.userError "unexpected archive credential scope")
  let child : Error := {code := "EAPISCRIPT", message := "command failed"}
  let missed : Error := {code := "E404", message := "optional archive absent"}
  let c : Causes := {child := some child,download := some missed}
  unless (c.choose invalid).code == "EAPISCRIPT" &&
      (({c with child := none} : Causes).choose invalid).code == "E404" &&
      (({} : Causes).choose invalid).code == "EAPIPROTOCOL" do
    throw (IO.userError "optional error masked the transaction failure")

end Tests.ApiExecJob
