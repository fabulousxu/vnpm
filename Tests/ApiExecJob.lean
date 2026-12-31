import Vnpm.Proofs.ApiExecJob
import Vnpm.Proofs.ApiBroker

namespace Tests.ApiExecJob

open Vnpm Vnpm.Api Vnpm.Api.ExecJob

private def job (raw add observed : String) (mode : Json := .null) : Job :=
  let packages := Json.arr [.str raw]
  let seen := Json.arr [.str raw,.str observed,mode,.obj []]
  ({key := .arr [.str "/npx",packages,packages],dir := "/npx/1",cache := "/cache",
    add := [add],input := .obj [("gitManifests",.arr [seen]),("gitAgent",.str "/private")]} : Job)

/-- The manifest process pins the directory it inspected. Installations
    keep it on explicit revisions, while a bare #path: keeps npm's default. -/
def gitChecks : IO Unit := do
  let url := "git+https://example.invalid/repo.git#"
  let sha := "0000000000000000000000000000000000000001"
  let address := url ++ sha
  let pin := address ++ "::path:sub"
  let branch := url ++ "main::path:sub"
  let grants := Git.grants .reify (job branch branch pin (.str "main"))
  let some src := Git.repo? "/" branch | throw (IO.userError "expected Git request")
  let some fixed := Git.repo? "/" pin | throw (IO.userError "expected Git pin")
  let some root := Git.repo? "/" address | throw (IO.userError "expected Git root")
  let some inspected := Git.lookup grants src | throw (IO.userError "missing confirmed Git source")
  unless inspected.commit.text == sha && inspected.hint == .branch "main" &&
      inspected.agent.isNone && (Git.lookup grants fixed).isSome && (Git.lookup grants root).isNone do
    throw (IO.userError "wrong Git installation identity")
  let implicit := url ++ "path:sub"
  let original := Git.grants .reify (job implicit implicit pin)
  unless (Git.lookup original root).isSome && (Git.lookup original fixed).isNone do
    throw (IO.userError "bare #path changed Git selection")
  let file := "git+file:///example/repo#"
  let localRef := file ++ "main::path:sub"
  let localPin := file ++ sha ++ "::path:sub"
  let some localGit := Git.repo? "/" localRef | throw (IO.userError "expected local source")
  let some localFixed := Git.repo? "/" localPin | throw (IO.userError "expected local pin")
  let select := fun ref address =>
    let j := job ref ref address
    let item := Json.arr [.str ref,.str address,.null,.null]
    {j with input := j.input.set "gitManifests" (.arr [item])}
  let localJob := select localRef localPin
  let localGrants := Git.grants .reify localJob
  let some checked := Git.lookup localGrants localGit | throw (IO.userError "missing local inspection")
  unless checked.commit.text == sha && checked.agent.isNone && checked.ca.isNone &&
      checked.delays.isEmpty && !checked.shallow &&
      (Git.lookup localGrants localFixed).isSome && (Git.lookup localGrants fixed).isNone &&
      (Git.grants .reify (job localRef localRef localPin)).isEmpty &&
      (Git.grants .reify (select branch pin)).isEmpty &&
      (Git.grants .reify (select localRef pin)).isEmpty &&
      (Git.grants .ideal localJob).isEmpty do
    throw (IO.userError "local and remote installation records crossed")
  let changed := url ++ "1000000000000000000000000000000000000001"
  let other := "git+https://other.invalid/repo.git#" ++ sha ++ "::path:sub"
  let invalidJobs := [job branch branch address, job branch branch other, job branch pin pin,
    job pin branch pin, job address address changed, job branch branch branch,
    job branch branch pin (.str "--branch"), job branch branch (pin ++ "-extra")]
  unless invalidJobs.all (Git.grants .reify · |>.isEmpty) &&
      (Git.grants .ideal (job branch branch pin)).isEmpty do
    throw (IO.userError "unconfirmed Git installation was accepted")

def run : IO Unit := do
  gitChecks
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
