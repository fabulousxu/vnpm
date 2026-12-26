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
  -- smoke-tests/test/large-install.js: no root grants, no workspaces.
  -- The presence of all four commands and an explicit script marker
  -- must not schedule even one hook, and must not suppress linking.
  let marked := {item with target.pkg := pkg.set "hasInstallScript" (.bool true)}
  for links in [false,true] do
    let plan := batch {} [item, marked] links
    unless plan.before.map List.length == (if links then [0,0] else [0]) &&
        plan.after.map List.length == [0,0] && plan.bins.length == 2 do
      throw (IO.userError "ungranted dependency events or bin targets")
  let strict : Settings := {strict := true}
  unless unreviewed strict false item && !unreviewed {block with strict := true} false item &&
      !unreviewed {strict with ignore := true} false item &&
      !unreviewed strict true {item with target.workspace := true} do
    throw (IO.userError "strict admission")
  -- A freshly scanned .store target is deduplicated during local rebuild,
  -- even though the link itself may never run the target's scripts.
  let loc := "node_modules/.store/p@1.0.0/node_modules/p"
  let target := {Node.create "/app" loc pkg with inStore := true}
  let slot := Node.create "/app" "node_modules/p" pkg (some loc)
  let root := Node.create "/app" "" (.obj [("name", .str "app")])
  let .ok tree := Tree.build {root := "/app", home := "/home"} [root,slot,target] |
    throw (IO.userError "store inventory")
  let stored := {item with node := target, target}
  let diskLink := {item with node := slot, target}
  let (deps,links) := split tree [stored,diskLink]
  let globalTree := {tree with opts.global := true, appendState := none}
  unless deps.isEmpty && links.map (·.node.location) == [slot.location] &&
      (batch grant links true).hooks.isEmpty &&
      (batch grant (split tree [stored]).1 false).hooks.length == 3 &&
      (split globalTree [stored,diskLink]).1.map (·.node.location) == [loc] do
    throw (IO.userError "disk link and store target deduplication")
  IO.println "Build event order, authorization, hidden store links and independent bins passed."

end Tests.Build
