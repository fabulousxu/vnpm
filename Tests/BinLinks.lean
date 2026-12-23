import Vnpm.Lockfile.Rebuild
import Vnpm.Proofs.BinLinks
import Vnpm.Proofs.Rebuild
import Vnpm.Runtime.BinLinks

namespace Tests.BinLinks

open Vnpm Vnpm.Install.BinLinks Vnpm.Runtime

def run : IO Unit := do
  let ctx := Package.Spec.Context.mk "/p" "/home"
  let node := Graph.Node.create ctx.base "node_modules/a" (.obj [("version", .str "2.1.0")])
  for (spec, wanted) in [("a",true), ("a@^2",true), ("a@1",false), ("b",false),
      ("./node_modules/a",true), ("./a",false)] do
    let .ok parsed := Install.Rebuild.parse ctx spec | throw (IO.userError "invalid test spec")
    unless Install.Rebuild.applies parsed node == wanted do throw (IO.userError "wrong rebuild target")
  for spec in ["a@beta","a@file:x.tgz","a@npm:p","git+file:/r"] do
    if (Install.Rebuild.parse ctx spec).isOk then throw (IO.userError ("unexpected rebuild spec: " ++ spec))
  -- arborist/rebuild.js: place ordinary packages before links even if a
  -- linked package would sort first by path and competes for the same bin.
  let pkg := Json.obj [("bin", .obj [("tool", .str "script.js")])]
  let make := fun loc => Graph.Node.create ctx.base loc pkg
  let .ok tree := Graph.Tree.build {root := ctx.base, home := ctx.home} [
      make "", Graph.Node.create ctx.base "node_modules/A" pkg (some "packages/a"),
      make "packages/a", make "node_modules/z", make "node_modules/c"] |
    throw (IO.userError "link order tree")
  let nodes := tree.all.filter (·.parent == some "")
  unless (ordered tree nodes).map (·.name) == ["c","z","A"] &&
      (plan ctx.base tree nodes).map (·.script) == ["node_modules/c/script.js"] do
    throw (IO.userError "bin link precedence")
  let stale := {node with pkg := node.pkg.set "bin" (.str "a.sh")}
  let discovered := Json.obj [("install",.str "node-gyp rebuild")]
  let current := {stale with pkg := stale.pkg.set "scripts" discovered}
  let updated := normalizeAt (Std.HashMap.ofList [(node.location,current)]) stale
  let some found := updated[node.location]? | throw (IO.userError "lost bin owner")
  unless found.pkg.get "scripts" == discovered && Lockfile.Rebuild.script found.pkg &&
      ((normalizeAt {} stale)[node.location]?).isNone do
    throw (IO.userError "bin normalization replaced script evidence or recreated a deleted node")
  let a : Entry := ⟨"node_modules/.bin/a", "pkg/bin.js", "../pkg/bin.js"⟩
  let b : Entry := ⟨"node_modules/.bin/b", "other/bin.js", "../other/bin.js"⟩
  let c := {b with destination := a.destination}
  unless choose {} [a,b,c,b] == [a,b] && choose {} [c,b,a] == [c,b] do
    throw (IO.userError "bin collision order")
  let sample := "#!/bin/sh\r\na\r\n".toUTF8
  unless repair sample == "#!/bin/sh\na\r\n".toUTF8 && mode 0o644 0o022 == 0o755 &&
      mode 0o700 0o077 == 0o700 do throw (IO.userError "bin preparation")
  for text in ["", "#!\r\n", "a\r\n", "#foo\r\n", "#!a\nb\r\n", "#!" ++ String.ofList (List.replicate 2044 'x') ++ "b\r\n"] do
    unless repair text.toUTF8 == text.toUTF8 do throw (IO.userError "changed non-DOS script")
  IO.FS.withTempDir fun root => do
    IO.FS.createDir (root / "pkg")
    IO.FS.writeBinFile (root / a.script) sample
    IO.Prim.setAccessRights (root / a.script) 0o640
    let .error e ← (Transaction.withSession root fun tx => do
      Executables.create tx b 0o022
      Executables.create tx a 0o022
      unless (← Executables.readTarget (root / a.destination)) == a.target &&
          (← IO.FS.readBinFile (root / a.script)) == repair sample do throw (IO.userError "bin not repaired")
      throw (IO.userError "bin rollback") : IO Unit).toBaseIO | throw (IO.userError "expected bin failure")
    unless e.toString == "bin rollback" && (← Transaction.kind (root / "node_modules")).isNone &&
        (← IO.FS.readBinFile (root / a.script)) == sample && (← Pack.modes root [a.script]) == #[0o640] do
      throw (IO.userError s!"bin rollback failed: {e}")
  IO.println "Executable collision order, mode and shebang repair, reversible link publication passed."

end Tests.BinLinks
