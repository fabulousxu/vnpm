import Vnpm.Install.Link
import Vnpm.Runtime.GlobalLayout

namespace Tests.SiblingBins

open Vnpm Vnpm.Runtime Vnpm.Graph

private def sources : IO Unit := do
  let entry : Install.BinLinks.Entry := ⟨"node_modules/.bin/go", "../app-tools/bin/go", "../a/bin/go"⟩
  let row : Install.BinLinks.Owned := ⟨entry, "/app-tools", true⟩
  let rel := {entry with script := "bin/go"}
  let pick := Install.Link.binSource "/app"
  unless pick row [] == some (.readOnly, rel) &&
      pick row ["/app-tools"] == some (.explicitRoot, rel) &&
      pick row ["/app-tools-other"] == some (.readOnly, rel) &&
      (pick {row with linked := false} ["/app-tools"]).isNone do
    throw (IO.userError "wrong sibling bin authorization")
  for script in ["../app-tools-other/x", "../app-tools/.git/config", "../app-tools/../app/other"] do
    if (pick {row with entry := {entry with script}} ["/app-tools"]).isSome then
      throw (IO.userError s!"unexpected external script: {script}")

-- Arborist rebuild.js, 'rebuild bin links for all nodes if no nodes specified'.
-- The dependency and link queues run separately but reserve destinations once.
private def check (failLate : Bool) (base : System.FilePath) : IO Unit := do
  let root := base / "app"
  let sibling := base / "app-tools"
  let bin := root / "node_modules/.bin"
  let ready := "#!/bin/sh\nexit 0\n"
  let protectedScript := "#!/bin/sh\r\nexit 0\r\n"
  IO.FS.createDir sibling
  IO.FS.createDirAll (root / "node_modules/z")
  IO.FS.createDir bin
  symlink "../../app-tools" (root / "node_modules/a")
  symlink "../old/first" (bin / "first")
  IO.FS.writeFile (bin / "last") "previous"
  IO.FS.writeFile (sibling / "ready") ready
  IO.Prim.setAccessRights (sibling / "ready") 0o755
  IO.FS.writeFile (sibling / "repair") protectedScript
  IO.Prim.setAccessRights (sibling / "repair") 0o644
  let deps := Json.obj [("bin", .obj [("reserved", .str "absent")])]
  let bins : Json.Fields := [("reserved", .str "repair"), ("first", .str "ready")]
  let pkg := Json.obj [("bin", .obj (bins ++ if failLate then [("last", .str "repair")] else []))]
  let node := Node.create root.toString
  let .ok tree := Tree.build {root := root.toString, home := base.toString}
      [node "" (.obj []), node "node_modules/z" deps, node "../app-tools" pkg,
       Node.create root.toString "node_modules/a" pkg (some "../app-tools")] |
    throw (IO.userError "invalid sibling bin tree")
  let some dep := tree.node? "node_modules/z" | throw (IO.userError "missing dependency")
  let some link := tree.node? "node_modules/a" | throw (IO.userError "missing link")
  let published ← IO.mkRef false
  let checkFirst := do
    unless (← Executables.readTarget (bin / "first")) == "../a/ready" &&
        (← IO.FS.readFile (bin / "first")) == ready do
      throw (IO.userError "sibling bin must resolve through the installed slot")
  let before := fun (action : Install.Transaction.Action) => do
    if let .move "node_modules/.bin/last" _ := action then
      checkFirst
      published.set true
  let result ← (Transaction.withSession root (before := before) fun tx =>
    Runtime.GlobalLayout.withScope tx tree [dep, link] [] fun scope => do
      Runtime.GlobalLayout.build scope tree [dep]
      Runtime.GlobalLayout.build scope tree [link]).toBaseIO
  match result with
  | .ok _ =>
    if failLate then throw (IO.userError "expected refusal to repair a read-only source")
    checkFirst
  | .error e =>
    unless failLate && (← published.get) && e.toString.contains "Refusing to modify external executable" &&
        (← Executables.readTarget (bin / "first")) == "../old/first" do
      throw (IO.userError s!"missing sibling bin rollback: {e}")
  unless (← Transaction.kind (bin / "reserved")).isNone &&
      (← IO.FS.readFile (bin / "last")) == "previous" &&
      (← IO.FS.readFile (sibling / "repair")) == protectedScript &&
      (← Pack.modes sibling ["ready", "repair"]) == #[0o755, 0o644] do
    throw (IO.userError "changed a reserved destination, previous bin, or sibling source")

def run : IO Unit := do
  sources
  for failLate in [false, true] do IO.FS.withTempDir (check failLate)
  IO.println "Sibling bin reservations across rebuild queues and late rollback passed."

end Tests.SiblingBins
