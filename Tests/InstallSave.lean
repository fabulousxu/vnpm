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
  IO.println "Install save destinations, original peer duplicates and optional dependency output passed."

end Tests.InstallSave
