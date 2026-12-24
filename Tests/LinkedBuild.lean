import Vnpm.Proofs.LinkedBuild

namespace Tests.LinkedBuild

open Vnpm Graph Lifecycle Install

def run : IO Unit := do
  let opts : Graph.Options := {
    root := "/app",home := "/home",linked := true,workspaces := [("p","/app/p")] }
  let app := Json.obj [("name",.str "app"),("workspaces",.arr [.str "p"])]
  let pkg := Json.obj [("name",.str "p"),("version",.str "1.0.0")]
  let root := Node.create "/app" "" app
  let member := Node.create "/app" "p" pkg
  let nodes := [root, member]
  let slot := "node_modules/p"
  let .ok tree := Actual.build opts nodes .null | throw (IO.userError "workspace tree")
  let some link := tree.node? slot | throw (IO.userError "missing workspace slot")
  unless link.isLink && link.synthesized && link.target == "p" && link.workspace &&
      (tree.edgesOut "").any (fun e => e.dest == some slot && e.kind == .workspace) do
    throw (IO.userError "virtual workspace link")
  let declared := app.set "peerDependencies" (.obj [("p",.str "*")])
  let used := [root,member,Node.create "/app" slot pkg]
  unless (Actual.workspaces opts [{root with pkg := declared},member]).length == 2 &&
      (Actual.workspaces opts used).length == 3 &&
      (Actual.workspaces {opts with linked := false} nodes).length == 2 do
    throw (IO.userError "workspace link shadowed a real slot or missing dependency")
  -- load-actual.js #linkActualWorkspaces compares root.children by
  -- normalized name, and pkg declarations by their literal keys.
  let second := Node.create "/app" "second" (pkg.set "name" (.str "Ｐ"))
  let alias := Node.create "/app" "node_modules/Ｐ" second.pkg (some "second")
  let both := opts.withWorkspaceMap [("p","/app/p"),("Ｐ","/app/second")]
  let ws := [root,member,second]
  let extra := fun (o : Graph.Options) (xs : List Node) =>
    ((Actual.workspaces o xs).filter (·.synthesized)).map (fun n => (n.name,n.target))
  unless extra both (ws ++ [alias]) == [] && extra both ws == [("p","p")] &&
      extra (opts.withWorkspaceMap both.workspaces.reverse) ws == [("Ｐ","second")] &&
      extra both [root,second] == [("Ｐ","second")] &&
      extra both [{root with pkg := declared},member,second] == [("Ｐ","second")] &&
      extra both (ws ++ [Node.create "/app" "node_modules/x/node_modules/Ｐ" second.pkg]) == [("p","p")] do
    throw (IO.userError "linked workspace names, occupancy and declaration keys")
  let nested := Node.create "/app" "node_modules/x" pkg
  let under := Node.create "/app" "node_modules/x/inner" pkg
  let internal := Node.create "/app" "node_modules/x/node_modules/p" pkg (some under.location)
  let direct := Node.create "/app" slot pkg (some "p")
  let .ok full := Tree.build opts [root,member,direct,nested,under,internal] |
    throw (IO.userError "retained link tree")
  let p : Diff.Plan := {unchanged := #[slot,"p",nested.location,internal.location,"absent"]}
  unless (Rebuild.retained full {} p).map (·.location) == [slot] &&
      (Rebuild.retained full {} {p with ignored := .ofList [slot]}).isEmpty do
    throw (IO.userError "retained unmanaged links")
  let src := ScriptIdentity.subject tree (ScriptIdentity.linkIndex tree) member
  let scripts := Json.obj [("prepare",.str "prepare"),("install",.str "install")]
  let stored := "node_modules/.store/p@1/node_modules/p"
  let e : Isolated.Item := {kind := .link,origin := "p",path := slot,name := "p",target := some stored}
  let physical := Node.create "/app" slot pkg (some stored)
  let item := LinkedBuild.buildItem src member physical e true scripts
  let bypass : Build.Settings := {bypass := true}
  unless item.storeLink && item.target.location == "p" && item.target.path == physical.realpath &&
      (Build.batch bypass [item] false).hooks.isEmpty && (Build.batch bypass [item] false).bins.length == 1 &&
      LinkedBuild.linkPhase .undeclared && !LinkedBuild.linkPhase .link do
    throw (IO.userError "store link hook duplication")
  IO.println "Linked script policy, virtual workspace inventory and retained link ownership passed."

end Tests.LinkedBuild
