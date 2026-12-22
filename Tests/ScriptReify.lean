import Vnpm.Proofs.ScriptReify
import Vnpm.Lifecycle.Process

namespace Tests.ScriptReify

open Vnpm Vnpm.Graph Vnpm.Lifecycle Vnpm.Lifecycle.Reify

def run : IO Unit := do
  let scripts := Json.obj [("dependencies",.str "middle"),("postdependencies",.str "end"),
                           ("predependencies",.str "first"),("install",.str "other")]
  let pkg := Json.obj [("name",.str "p"),("version",.str "1.0.0"),("scripts",scripts)]
  unless (root false false false true pkg).map Prod.fst == changes &&
      (root true false false true pkg).isEmpty && (root false false true true pkg).isEmpty &&
      (root false true false true pkg).isEmpty && (root false false false false pkg).isEmpty do
    throw (IO.userError "dependency change events")
  let n := Node.create "/app" "node_modules/p" pkg
  let identity : ScriptIdentity.Subject := {
    ctx := ⟨"/app","/home"⟩,rootReal := "/app",path := n.path,realpath := n.path
    resolved := "https://registry.invalid/p/-/p-1.0.0.tgz",registry := true,edges := [("p","*")] }
  let item : Build.Item := ⟨n,n,identity,{},false⟩
  let strict : Build.Settings := {strict := true}
  let approved := [("p",Json.bool true)]
  let temporary := cacheAccess {}
  let ordinary := explicit "install" {}
  let grant := cacheAccess {entries := approved}
  let member := {item with node.workspace := true}
  let cfg := ({} : Config.Layers).set .cli {bindings := [("strict-allow-scripts",.flag true)]}
  unless (temporary.hooks false false false true pkg).isEmpty &&
      (grant.hooks false false false true pkg).isEmpty &&
      (ordinary.hooks false false false true pkg).map Prod.fst == changes &&
      !Build.runnable (temporary.build cfg) member &&
      Build.unreviewed (temporary.build cfg) false member &&
      Build.runnable (grant.build cfg) member &&
      Build.runnable (ordinary.build cfg) member &&
      !Build.unreviewed (ordinary.build cfg) false member do
    throw (IO.userError "cache manifest acquired project script permission")
  let lookup := fun (_ : String) => some (pkg.set "hasInstallScript" (.bool true))
  let hidden := {item with target := Build.remember n .null}
  let some record := temporary.evidence (temporary.build cfg) lookup hidden
    | throw (IO.userError "missing cache script evidence")
  unless Build.unreviewed (temporary.build cfg) false record &&
      (Build.commands hidden false).isEmpty &&
      (temporary.evidence strict (fun _ => some pkg) hidden).isNone &&
      (ordinary.evidence (ordinary.build cfg) lookup hidden).isNone &&
      (temporary.evidence {strict with ignore := true} lookup hidden).isNone &&
      (temporary.evidence {strict with strict := false} lookup hidden).isNone &&
      !LinkedBuild.includeRoot {temporary.build cfg with bypass := true} false do
    throw (IO.userError "unexpected cache script policy")
  let checkOnly := {strict with reviewOnly := some approved}
  let owner := {strict with owners := [n.realpath]}
  unless Build.unreviewed strict false item && !Build.unreviewed checkOnly false item &&
      !Build.runnable checkOnly item && !Build.unreviewed owner false item && !Build.runnable owner item &&
      Build.runnable {strict with entries := approved} item do
    throw (IO.userError "review-only policy incorrectly authorized execution")
  unless [1,2,12,15].all Process.trapped && [9,13].all (!Process.trapped ·) do
    throw (IO.userError "reify signal disposition")
  IO.println "Dependency-change events, review-only grants and transactional signals passed."

end Tests.ScriptReify
