import Vnpm.Proofs.LinkScripts

namespace Tests.LinkScripts

open Vnpm Lifecycle

def run : IO Unit := do
  let grants := [("file:p",Json.bool true)]
  let policy : AllowScripts.Resolution := {entries := grants,source := some "package.json"}
  let globalStep := Link.access .installGlobal policy
  let localStep := Link.access .linkLocal policy
  let bare := Link.access (.exportProject ["/app"]) policy
  unless globalStep.preflight && !globalStep.report && localStep.report && !localStep.preflight &&
      (globalStep.build {}).entries == grants && (localStep.build {}).entries == grants &&
      (bare.build {}).entries.isEmpty && (bare.build {}).owners == ["/app"] &&
      (bare.build {}).reviewOnly == some grants && !(Link.resolvePolicy true false) &&
      Link.resolvePolicy true true && Link.resolvePolicy false false do
    throw (IO.userError "link execution and review policies")
  let n := Graph.Node.create "/global/lib" "../../app" (.obj [("scripts",.obj [("install",.str "echo")])])
  let link := Graph.Node.create "/global/lib" "node_modules/p" n.pkg (some n.location)
  let id : ScriptIdentity.Subject := {
    ctx := ⟨"/global/lib","/home"⟩,rootReal := "/global/lib",path := n.path,realpath := n.path
    resolved := "",registry := false,edges := [] }
  let item : Build.Item := ⟨link,n,id,{},false⟩
  let strict := {bare.build {} with strict := true}
  unless !Build.runnable strict item && !Build.unreviewed strict true item &&
      Build.unreviewed {strict with owners := []} true item do
    throw (IO.userError "bare link owner was incorrectly granted execution")
  IO.println "Global link preflight, local authorization and review-only owner paths passed."

end Tests.LinkScripts
