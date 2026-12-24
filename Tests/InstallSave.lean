import Vnpm.Proofs.InstallSave

namespace Tests.InstallSave

open Vnpm Vnpm.Install

def run : IO Unit := do
  let ci : Save.Policy := ⟨"ci",true,true,false,false,true⟩
  let up : Save.Policy := ⟨"update",false,true,false,false,true⟩
  let dry := {up with dry := true}
  for name in ["package.json","member/package.json","package-lock.json","unrelated"] do
    if ci.permits name then throw (IO.userError ("ci would save " ++ name))
  unless ci.permits Save.hiddenFile && up.permits "package-lock.json" && !up.permits "package.json" &&
      !dry.permits Save.hiddenFile && !dry.permits "yarn.lock" do
    throw (IO.userError "incorrect lock save policy")
  let deps := Json.obj [("x",.str "*")]
  let old := Json.obj [("title",.str "x"),("dependencies",deps),("peerDependencies",deps)]
  let peer := Json.obj [("x",.str "1")]
  let result := Save.manifest old (.obj [("peerDependencies",peer)])
  unless result == .obj [("title",.str "x"),("peerDependencies",peer),("dependencies",peer)] do
    throw (IO.userError "lost original peer duplication")
  let both := Json.obj [("dependencies",deps), ("optionalDependencies",deps)]
  unless Save.manifest (.obj []) both == .obj [("optionalDependencies",deps)] do
    throw (IO.userError "wrote optional dependency twice")
  let names := ["z","é","e\u0301"]
  let extra := Json.obj [("peerDependencies", .obj (names.map fun x => (x, .str x)))]
  let c := Json.arr [.num 0,.num 0,.num 0]
  let z := Json.arr [.num 0,.num 0,.num 1]
  let some table := NameOrder.table? names (.arr [z,c,c]) |
    throw (IO.userError "complete table rejected")
  let some ranked := Save.checkedManifest (some table) (.obj []) extra |
    throw (IO.userError "complete ranks unavailable")
  unless (ranked.get "peerDependencies").fields.map Prod.fst == ["é","e\u0301","z"] &&
      (Save.checkedManifest none (.obj []) extra).isNone &&
      (Save.checkedManifest (some (table.erase "z")) (.obj []) extra).isNone do
    throw (IO.userError "unstable peer order or incomplete ranking accepted")
  -- arborist/reify.js updateNodes dereferences explicitly added edges only.
  let tree : Graph.Tree := {
    opts := {root := "/p", home := "/home"}, order := []
    nodes := {}, slots := {}, outgoing := {}, incoming := {} }
  let settings : Resolver.Settings := {
    host := ⟨"linux", "x64", "glibc"⟩, target := ⟨"linux", "x64", "glibc"⟩, explicit := [("","x")] }
  let requests : Resolver.Requests.Prepared := {tree, settings}
  let save := {up with save := true}
  let add := {requests with resolvedAdd := Resolver.Requests.namedAdds "" [("x","file:x")]}
  unless !save.missingAdd tree false requests && save.missingAdd tree false add &&
      !save.missingAdd tree true add && !ci.missingAdd tree false add &&
      !up.missingAdd tree false add && !dry.missingAdd tree false add do
    throw (IO.userError "an unresolved explicit addition must fail only on save")
  IO.println "Install save destinations, original peer duplicates and optional dependency output passed."

end Tests.InstallSave
