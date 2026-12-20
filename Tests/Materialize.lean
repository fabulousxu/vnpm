import Vnpm.Proofs.Materialize

namespace Tests.Materialize

open Vnpm Vnpm.Graph Vnpm.Install

def run : IO Unit := do
  let node := Node.create "/p" "node_modules/@scope/pkg" (.obj []) (some "work/pkg")
  let member := {node with parent := some ""}
  let empty : Diff.Plan := {}
  let plan := {empty with changes := #[⟨.add member, ""⟩]}
  let .ok jobs := Materialize.tasks plan | throw (IO.userError "scoped link refused")
  unless jobs.length == 1 && Materialize.createsModules jobs do
    throw (IO.userError "missing root node_modules")
  for n in [node, {member with name := "../secret", location := "node_modules/../secret"},
            {member with parent := some "../other", location := "../other/node_modules/@scope/pkg"},
            {member with parent := some ".git", location := ".git/node_modules/@scope/pkg"},
            {member with location := "package.json"}] do
    if (Materialize.tasks {empty with changes := #[⟨.remove n, ""⟩]}).isOk then
      throw (IO.userError ("unsafe install action " ++ n.location))
  let .ok tree := Tree.build {root := "/p", home := "/home"} [Node.create "/p" "" (.obj [])] |
    throw (IO.userError "invalid tree")
  unless Materialize.linkTarget tree member == "../../work/pkg" do
    throw (IO.userError "wrong relative link")
  IO.println "Installation destination checks and scoped link targets passed."

end Tests.Materialize
