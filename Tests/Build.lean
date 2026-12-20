import Vnpm.Proofs.Build

namespace Tests.Build

open Vnpm Vnpm.Graph Vnpm.Lifecycle Vnpm.Lifecycle.Build

def run : IO Unit := do
  let scripts := Json.obj ((events true).map (fun k => (k,Json.str ("run-" ++ k))))
  let pkg := Json.obj [("name",.str "p"),("version",.str "1.0.0"),("scripts",scripts)]
  let p := Node.create "/app" "node_modules/p" pkg
  let link := Node.create "/app" "node_modules/p" pkg (some "linked")
  let identity : ScriptIdentity.Subject :=
    {ctx := ⟨"/app","/home"⟩,rootReal := "/app",path := p.path,realpath := p.path
     resolved := "https://r/p/-/p-1.0.0.tgz",registry := true,edges := [("p","*")]}
  let item : Item := ⟨p,p,identity,{},false⟩
  let grant : Settings := {entries := [("p",.bool true)]}
  let block := {grant with entries := ("p@1.0.0",.bool false) :: grant.entries}
  let names := fun (b : Batch) => b.hooks.map (·.event)
  unless names (batch grant [item] false) == ["preinstall","install","postinstall"] &&
      names (batch grant [item] true) == events true &&
      (batch block [item] false).hooks.isEmpty && (batch block [item] false).bins.length == 1 &&
      (batch {grant with ignore := true,bypass := true} [item] false).hooks.isEmpty &&
      (batch grant [{item with payload := true}] false).hooks.isEmpty &&
      (batch grant [{item with node := link,target.inStore := true}] false).hooks.isEmpty &&
      (batch {} [{item with node.workspace := true}] true).hooks.length == 4 &&
      (batch {block with bypass := true} [item] false).hooks.length == 3 do
    throw (IO.userError "build queue authorization or phase order")
  let strict : Settings := {strict := true}
  unless unreviewed strict false item && !unreviewed {block with strict := true} false item &&
      !unreviewed {strict with ignore := true} false item &&
      !unreviewed strict true {item with target.workspace := true} do
    throw (IO.userError "strict admission")
  IO.println "Build event order, authorization, hidden store links and independent bins passed."

end Tests.Build
