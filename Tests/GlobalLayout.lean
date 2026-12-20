import Vnpm.Proofs.GlobalLayout
import Vnpm.Runtime.GlobalLayout

namespace Tests.GlobalLayout

open Vnpm Vnpm.Runtime Graph Vnpm.Install.GlobalLayout

def rollback (base : System.FilePath) : IO Unit := do
  let root := base / "prefix/lib"
  let pkg := base / "project"
  Vnpm.Runtime.GlobalLayout.prepare root.toString
  IO.FS.createDir pkg
  let content := "#!/bin/sh\r\nexit 0\n".toUTF8
  IO.FS.writeBinFile (pkg / "script") content
  IO.Prim.setAccessRights (pkg / "script") 0o640
  let manifest := Json.obj [("name", .str "p"), ("version", .str "1.0.0"),
    ("bin", .obj [("run", .str "script")])]
  let app := Node.create root.toString "" (.obj [])
  let loc := "node_modules/p"
  let target := Node.create root.toString "../../project" manifest
  let link := Node.create root.toString loc manifest (some target.location)
  let .ok t := Tree.build {global := true,root := root.toString,home := base.toString} [app,link,target] |
    throw (IO.userError "global link tree")
  let some n := t.node? loc | throw (IO.userError "missing link")
  let allowed := [pkg.toString]
  if !external (base / "prefix").toString t n allowed || external (base / "prefix").toString t n [] then
    throw (IO.userError "bin source authorization")
  let .error err ← (Transaction.withSession root fun tx =>
    Runtime.GlobalLayout.withScope tx t [n] allowed fun scope => do
      let temp ← tx.fresh
      symlink "../../../project" (root / temp)
      tx.publish temp loc
      let [entry] := Install.BinLinks.plan scope.links.root.toString t [n] | throw (IO.userError "bin plan")
      let (source,e) ← Runtime.GlobalLayout.source scope entry
      unless source.root == pkg && e.script == "script" && e.destination == "bin/run" &&
          e.target == "../lib/node_modules/p/script" do throw (IO.userError "slot layout")
      let staged ← scope.links.fresh
      symlink e.target (scope.links.root / staged)
      scope.links.publish staged e.destination
      Executables.fix source e.script 0o022
      unless (← IO.FS.readBinFile (base / "prefix/bin/run")) == Install.BinLinks.repair content do
        throw (IO.userError "link did not resolve to repaired file")
      throw (IO.userError "injected global failure") : IO Unit).toBaseIO |
        throw (IO.userError "missing failure")
  unless err.toString == "injected global failure" && (← Transaction.kind (base / "prefix/bin")).isNone &&
      (← Transaction.kind (root / "node_modules")).isNone && (← Pack.modes pkg ["script"]) == #[0o640] &&
      (← IO.FS.readBinFile (pkg / "script")) == content do
    throw (IO.userError s!"global rollback error: {err}")
  for dir in [pkg,root,base / "prefix"] do
    if (← dir.readDir).any (·.fileName.startsWith ".vnpm-") then throw (IO.userError "leaked staging")

def run : IO Unit := do
  let slot := "/opt/lib/node_modules/p"
  let bin := "/opt/bin/run"
  for link in ["../lib/node_modules/p/file","/opt/lib/node_modules/p","../lib/node_modules/p/bin/run"] do
    unless mayWrite slot bin true (some link) false do throw (IO.userError ("foreign ownership: " ++ link))
  for link in ["../lib/node_modules/p2/file","/opt/lib/node_modules/P/file","/other","../lib/node_modules/p/../q"] do
    if mayWrite slot bin true (some link) false then throw (IO.userError ("overwriting foreign bin: " ++ link))
  unless isBin "bin/run" && !isBin "bin/a/b" && !isBin "bin/.." && !isBin "other/run" do
    throw (IO.userError "wrong global executables directory")
  IO.FS.withTempDir rollback
  IO.println "Global bin ownership, authorized external targets and three-root rollback passed."

end Tests.GlobalLayout
