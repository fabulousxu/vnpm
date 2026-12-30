import Vnpm.Proofs.ReviewFinish
import Vnpm.Runtime.ExecuteInstall

namespace Tests.ReviewFinish

open Vnpm Vnpm.Graph Vnpm.Lifecycle Vnpm.Lifecycle.Review System

private def package (name : String) : Json :=
  .obj [("name",.str name),("version",.str "1.0.0")]

private def scripted (name : String) : Json :=
  (package name).set "scripts" (.obj [("install",.str ("echo " ++ name))])

private def depends (name spec : String) : Json :=
  (package "root").set "dependencies" (.obj [(name,.str spec)])

private def inventory (root : FilePath) (pkg : Json) (nodes : List Node) : IO Tree := do
  IO.FS.writeFile (root / "package.json") (pkg.render "")
  let opts : Graph.Options := {root := root.toString, home := (root / "home").toString}
  match Tree.build opts (Node.create opts.root "" pkg :: nodes) >>= Flags.calculate with
  | .ok tree => return tree
  | .error e => throw (IO.userError e.message)

private def context (root : FilePath) (strict : Bool) : IO Runtime.Reify.Context := do
  let ctx : Config.Context := {
    cwd := root.toString, home := (root / "home").toString,
    appRoot := (root / "npm").toString, nodeExe := ← Runtime.currentNode, env := []}
  let options : Config.Bindings := [("prefix",.text ctx.cwd), ("offline",.flag true),
    ("json",.flag true), ("audit",.flag false), ("strict-allow-scripts",.flag strict)]
  let some doc := CLI.lookupDoc? "" "install" | throw (IO.userError "install command doc")
  let .ok loaded ← Runtime.load ctx {positional := ["install"], options} |
    throw (IO.userError "post-install configuration")
  let .ok prepared ← Runtime.Reify.prepare loaded doc [] |
    throw (IO.userError "post-install context")
  let .ok configured ← Runtime.Reify.configure prepared |
    throw (IO.userError "post-install policy")
  unless Reify.strict configured.display == strict do throw (IO.userError "wrong review mode")
  return configured

private def report (tree : Tree) (ctx : Runtime.Reify.Context)
    (expected : List (String × String × String)) : IO Unit := do
  let pending ← Runtime.Review.collect tree (ctx.access.options ctx.display)
  let entries := pending.map fun e =>
    (e.node.name, e.node.location, e.scripts)
  unless entries == expected.map (fun (name,loc,body) => (name,loc,[("install",.str body)])) do
    throw (IO.userError s!"unexpected post-install entries: {repr entries}")
  let output ← Runtime.Reify.report ctx {tree, plan := {}, summary := {}, messages := "", checked := none}
  let .ok parsed := Json.parse output.stdout | throw (IO.userError s!"missing report: {repr output}")
  let rows := expected.map fun (name,loc,body) =>
    Json.obj [("name",.str name),("version",.str "1.0.0"),("path",.str (Config.Path.absolute tree.opts.root loc)),
      ("scripts",.obj [("install",.str body)])]
  unless output.exitCode == 0 && output.stderr == "" && parsed.get? "unreviewedScripts" == some (.arr rows) do
    throw (IO.userError s!"unexpected script report: {repr output}")

-- test/lib/utils/reify-finish.js #3–4. The slot supplies a real incoming
-- link but must not be reported a second time. Reuse one tree in both modes.
private def disconnected : IO Unit := IO.FS.withTempDir fun root => do
  let base := root.toString
  let orphan := Node.create base "detached/orphan" (scripted "orphan")
  let attached := Node.create base "node_modules/attached" (scripted "attached")
  let linked := Node.create base "detached/linked" (scripted "linked")
  let slot := Node.create base "node_modules/linked" linked.pkg (some linked.location)
  let tree ← inventory root (package "root") [orphan,attached,linked,slot]
  let all ← Runtime.Review.collect tree {}
  let shapes := all.map fun e => (e.node.name, (tree.flagsAt e.node.location).extraneous,
    e.node.parent.isSome, e.identity.links.length)
  unless shapes == [("orphan",true,false,0), ("attached",true,true,0), ("linked",true,false,1)] do
    throw (IO.userError s!"wrong post-install candidates: {repr shapes}")
  for strict in [false,true] do
    report tree (← context root strict) [("attached",attached.location,"echo attached"),
      ("linked",linked.location,"echo linked")]

-- #5. The committed graph still has a version. Only the disk copy is
-- malformed, so the advisory must include the native build, without running it.
private def malformedNative : IO Unit := IO.FS.withTempDir fun root => do
  let dep := Node.create root.toString "node_modules/dep" (package "dep")
  let tree ← inventory root (depends "dep" "*") [dep]
  let path := FilePath.mk dep.path
  IO.FS.createDirAll path
  IO.FS.writeFile (path / "package.json") "{"
  IO.FS.writeFile (path / "binding.gyp") "{}"
  let (_,err) ← Runtime.Actual.readManifest dep.path
  unless (err.map (·.code)) == some "EJSONPARSE" && Lockfile.Rebuild.registryDependency tree dep.location do
    throw (IO.userError "missing malformed registry manifest")
  report tree (← context root false) [("dep",dep.location,"node-gyp rebuild")]
  unless (← IO.FS.readFile (path / "package.json")) == "{" &&
      (← IO.FS.readFile (path / "binding.gyp")) == "{}" do
    throw (IO.userError "advisory changed installed files")

-- test/lib/utils/allow-scripts-prune.js #1. Keep the three representations
-- distinct until the production manifest reader has processed the field.
private def nullish : IO Unit := IO.FS.withTempDir fun root => do
  let pkg := {Node.create root.toString "node_modules/pkg" (scripted "pkg") with
    resolved := "https://registry.npmjs.org/pkg/-/pkg-1.0.0.tgz"}
  let tree ← inventory root (depends "pkg" "*") [pkg]
  let active ← Runtime.Review.collect tree {} true
  let [found] := active | throw (IO.userError "missing registry entry")
  unless found.identity.registry && found.scripts == [("install",.str "echo pkg")] do
    throw (IO.userError "missing registry script")
  for policy in [some (Json.obj []), some Json.null, none] do
    let raw := ((package "root").assign "allowScripts" policy).render ""
    let .ok doc := Package.decode "package.json" raw | throw (IO.userError "prune manifest")
    let (remaining,removed) := prune found.identity.ctx (if policy.isSome then [] else active)
      (InstallScripts.existing doc)
    unless doc.content.get? "allowScripts" == policy && remaining.isEmpty && removed.isEmpty do
      throw (IO.userError s!"empty policy changed: {raw}")

-- #3. Both the grant and the resolved source use the same absolute key.
private def absoluteFile : IO Unit := IO.FS.withTempDir fun root => do
  let key := "file:" ++ (root / "local.tgz").toString
  let localNode := {Node.create root.toString "node_modules/local" (scripted "local") with resolved := key}
  let policy := [(key, Json.bool true)]
  let source := (depends "local" "file:local.tgz").set "allowScripts" (.obj policy)
  let tree ← inventory root source [localNode]
  let entries ← Runtime.Review.collect tree {} true
  let [entry] := entries | throw (IO.userError "missing local entry")
  let .ok doc := Package.decode "package.json" (source.render "") | throw (IO.userError "local policy")
  let (remaining,removed) := prune entry.identity.ctx entries (InstallScripts.existing doc)
  unless !entry.identity.registry && entry.identity.resolved == key &&
      entry.scripts == [("install",.str "echo local")] &&
      remaining == policy && removed.isEmpty do
    throw (IO.userError s!"absolute file policy lost: {repr remaining}, {repr removed}")

def run : IO Unit := do
  disconnected
  malformedNative
  nullish
  absoluteFile
  IO.println "Post-install advisory order, malformed native manifests and prune classification passed."

end Tests.ReviewFinish
