import Vnpm.Install.BundlePayload
import Tests.InstallDiff

namespace Tests.BundlePayload

open Vnpm Graph Install.BundlePayload

def exampleTree (direct : Bool) : Except Graph.Error Tree := do
  let raw := r#"{"nodes":{"":{"dependencies":{"p":"1"}},"node_modules/p":{"name":"p","version":"1.0.0","dependencies":{"b":"1","c":"*"},"bundleDependencies":["b"]},"node_modules/c":{"name":"c","version":"1.0.0"}}}"#
  let raw := if direct then raw.replace "\"p\":\"1\"" "\"p\":\"1\",\"c\":\"*\"" else raw
  let .ok data := Json.parse raw | throw ⟨"","Invalid payload fixture"⟩
  InstallDiff.load data

def run : IO Unit := do
  for direct in [false,true] do
    let .ok t := exampleTree direct | throw (IO.userError "missing bundle example")
    let owner := "node_modules/p"
    let .ok pkg := Json.parse r#"{"name":"b","version":"1.0.0","dependencies":{"c":"1"},"_resolved":"file:outside","_integrity":"x"}"# |
      throw (IO.userError "invalid manifest")
    for name in ["../escape",".git","node_modules","@s/../../x","/root"] do
      if (child t.opts owner owner name pkg).toOption.isSome then throw (IO.userError ("allowed package " ++ name))
    let .ok b := child t.opts owner owner "b" pkg | throw (IO.userError "rejected valid child")
    let .ok c := child t.opts owner owner "c" (pkg.set "name" (.str "c") |>.erase "dependencies") |
      throw (IO.userError "rejected sibling")
    let .ok inv := attach t [⟨owner,[b,c]⟩] | throw (IO.userError "cannot attach package")
    if (b.node.pkg.get? "_resolved").isSome || (b.node.pkg.get? "_integrity").isSome then
      throw (IO.userError "accepted self-reported source")
    if inv.tree.nodes.contains "node_modules/c" != direct || inv.dropped.contains "node_modules/c" == direct then
      throw (IO.userError "incorrect shadow pruning")
    if Bundle.bundler inv.tree c.node.location != some owner then throw (IO.userError "lost transitive child")
    if (attach t [⟨owner,[b,b]⟩]).toOption.isSome then throw (IO.userError "accepted duplicate")
    let item := Install.Diff.Change.mk (.add b.node) owner
    let changed := Install.Diff.Change.mk (.change b.node b.node) owner
    let tasks : Install.Diff.Plan := {changes := #[item,changed]}
    unless (buildOnly inv tasks).map (·.location) == [b.node.location] &&
        (buildOnly inv {tasks with ignored := ({} : Locations).insert b.node.location}).isEmpty &&
        (actions inv tasks).changes.isEmpty do
      throw (IO.userError "bundled build and physical installation queues")
    let m : Mounts := ({} : Mounts).insert b.node.location ("/home/p","/stage")
    let bin := "/home/p/node_modules/.bin/q"
    unless binView m b.node.location bin == some "/stage/node_modules/.bin/q" &&
        binView m "unrelated" bin == some bin do
      throw (IO.userError "bundle link lookup")
    for path in ["/home/p-other/node_modules/run","/home/p/node_modules/../../escape",
        "/home/p/node_modules/.git/metadata","/home/p/node_modules//entry"] do
      if (binView m b.node.location path).isSome then throw (IO.userError "escaping bundle path")
    let edits := actions inv {changes := #[item],visits := [item],unchanged := #[c.node.location]}
    unless edits.changes.isEmpty && edits.visits.isEmpty && edits.unchanged.isEmpty do
      throw (IO.userError "bundle contents were scheduled a second time")
  IO.println "Bundled payload placement, identity, shadow reachability and materialization checks passed."

end Tests.BundlePayload
