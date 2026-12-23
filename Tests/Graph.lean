import Vnpm.Graph.Ancestors
import Vnpm.Graph.Cached
import Vnpm.Graph.Actual
import Vnpm.Graph.Virtual
import Vnpm.Graph.Overrides
import Vnpm.Graph.Flags
import Vnpm.Graph.Tree
import Vnpm.Graph.Validity
import Vnpm.Graph.Dependency

namespace Tests.Graph

open Vnpm Vnpm.Graph

def run : IO Unit := do
  -- workspaces/arborist/test/node.js: dependency types, peer flags and workspaces.
  let pkg := Json.obj [("dependencies", .obj [("a", .str "^1"), ("b", .str "1")]),
      ("peerDependencies", .obj [("x", .str "*"), ("z", .str "1")]),
      ("peerDependenciesMeta", .obj [("x", .obj [("optional", .bool true)])]),
      ("devDependencies", .obj [("a", .str "^2")])]
  let .ok edges := Dependency.collect pkg | throw (IO.userError "load deps")
  unless edges.map (·.name) == ["z", "x", "b", "a"] &&
      edges.map (·.kind) == [.peer, .peerOptional, .prod, .dev] &&
      edges.getLast?.map (·.spec) == some "^2" do throw (IO.userError "edge precedence")
  let .ok nested := Dependency.collect pkg {
    top := false, legacyPeerDeps := true, workspaces := [("b", "/p/b")] } |
      throw (IO.userError "nested deps")
  unless nested == [⟨"b", "file:/p/b", .workspace, none, none⟩, ⟨"a", "^1", .prod, none, none⟩] do
    throw (IO.userError "workspace ownership")
  let bad := pkg.set "acceptDependencies" (.obj [("a", .bool false)])
  let .error msg := Dependency.collect bad | throw (IO.userError "non-string accept")
  unless msg == "accept field must be a string if provided" do throw (IO.userError "accept error")
  IO.println "Declared edge kinds, workspace ownership and dependency errors passed."

  -- workspaces/arborist/test/dep-valid.js and edge.js
  let dep : Dependency := { name := "x", spec := "bad tag", accept := some "^2", kind := .peerOptional }
  let origin : Origin := {ctx := ⟨"/p", "/home"⟩}
  let c : Candidate := {name := "x", version := "2.1.1"}
  let r := dep.validate origin c
  unless r.valid && r.errors.length == 1 && !(dep.validate origin { c with name := "X" }).valid do
    throw (IO.userError "alternate spec, name and error retention")
  unless dep.problem false true (some r) == some .peerLocal &&
      dep.problem false false none == none && dep.problem true true (some r) == none &&
      dep.problem true true (some ⟨false, []⟩) == some .invalid do
    throw (IO.userError "peer local and optional errors")
  let linked := { c with realpath := "/p/lib", isLink := true }
  let localDep := {dep with spec := "file:lib", accept := none}
  let install := {origin with installLinks := true}
  unless (localDep.validate origin linked).valid && !(localDep.validate install linked).valid &&
      (localDep.validate install {linked with workspace := true}).valid do
    throw (IO.userError "installLinks and workspace exceptions")
  IO.println "Dependency alternatives, invalid targets and peer placement passed."

  -- workspaces/arborist/test/node.js and link.js: resolve at the nearest parent.
  let child := "node_modules/a"
  let sub := "node_modules/a/node_modules/b"
  let make := Node.create "/p"
  let deps := Json.obj [("dependencies", .obj [("b", .str "1"), ("a", .str "*"), ("m", .str "*")])]
  let records := [make "" deps, make child deps, make "node_modules/b" (.obj [("version", .str "1.1.0")]),
      make sub (.obj [("version", .str "2.1.0")])]
  let .ok tree := Tree.build {root := "/p", home := "/home"} records |
    throw (IO.userError "tree construction")
  let edges := tree.edgesOut child
  unless edges.map (·.dest) == [some sub, some child, none] &&
      edges.map (·.problem) == [some .invalid, none, some .missing] &&
      (tree.edgesIn child).map (·.src) == ["", child] do
    throw (IO.userError "invalid nearer version, loop or missing edge")
  IO.println "Graph parent search, cycles, missing edges and reverse links passed."

  -- workspaces/arborist/test/calc-dep-flags.js: shared dev and optional subgraphs.
  let req := fun name => Json.obj [(name, Json.str "*")]
  let app := Json.obj [("devDependencies", req "a"), ("optionalDependencies", req "b")]
  let sharedReq := Json.obj [("dependencies", req "c")]
  let .ok shared := Tree.build {root := "/p", home := "/home"} [
      make "" app, make child sharedReq, make "node_modules/b" sharedReq,
      make "node_modules/c" (.obj [("dependencies", req "c")]), make "node_modules/orphan" (.obj [])] |
    throw (IO.userError "shared subtree")
  let .ok visited := Flags.calculate shared | throw (IO.userError "flag traversal")
  unless visited.flagsAt child == {dev := true} &&
      visited.flagsAt "node_modules/b" == {optional := true} &&
      visited.flagsAt "node_modules/c" == {devOptional := true} &&
      visited.flagsAt "node_modules/orphan" == Flags.initial do
    throw (IO.userError "propagating dev/optional intersection")
  let w : Flags.Work := {pending := [""], seen := {}, values := {}}
  let .error e := w.walk shared 0 | throw (IO.userError "silent work limit")
  unless e.message == "dependency flag work limit exceeded" do throw (IO.userError "work limit")
  IO.println "Flag propagation through shared subgraphs and resource exhaustion passed."

  -- workspaces/arborist/test/override-set.js, and Node.assertRootOverrides.
  let rule := Json.obj [("b", .str "2")]
  let .ok base := Tree.build {root := "/p", home := "/home"} [
      make "" (deps.set "overrides" rule), make child deps] |
    throw (IO.userError "root override setup")
  let .error conflict := Overrides.applyRoot base | throw (IO.userError "direct override accepted")
  unless conflict.code == "EOVERRIDE" do throw (IO.userError "direct override code")
  let .ok closed := Walk.reachable tree [child] | throw (IO.userError "reachability")
  unless closed.size == 2 && closed.contains child && closed.contains sub do
    throw (IO.userError "visited closure includes wrong shadowed target")
  IO.println "Direct overrides and finite graph reachability passed."

  -- workspaces/arborist/test/arborist/load-virtual.js: require a real target,
  -- reload the target version and invalidate stale flags after a manifest change.
  let opts : Graph.Options := {root := "/p", home := "/home"}
  let badLink := Json.obj [("node_modules/x",
    .obj [("link", .bool true), ("resolved", .str "lib")])]
  let .error missing := Virtual.records opts (.obj []) badLink {} |
    throw (IO.userError "accepted missing link target")
  unless missing.code == "EMISSINGTARGET" do throw (IO.userError "missing link error code")
  let packages := badLink.set "lib" (.obj [("version", .str "1.0.0")])
  let raw := Json.obj [("lockfileVersion", .num 3), ("packages", packages)]
  let .ok state := Vnpm.Lockfile.load {} (Vnpm.Lockfile.parse raw.render) |
    throw (IO.userError "virtual fixture")
  let locals := Std.HashMap.ofList [("lib", Json.obj [("version", .str "2.0.0")])]
  let .ok virtual := Virtual.build opts state (.obj [("devDependencies", req "x")]) locals |
    throw (IO.userError "virtual graph")
  let some linkedNode := virtual.node? "node_modules/x" | throw (IO.userError "missing link")
  unless linkedNode.version == "2.0.0" && linkedNode.pkgid == "x@npm:lib@1.0.0" &&
      (virtual.flagsAt "lib").dev do throw (IO.userError "link identity or stale dev flag")
  IO.println "Virtual lock prerequisites, live link targets and flag invalidation passed."

  -- arborist/load-actual.js and Shrinkwrap.add: lock decoration requires consistent metadata.
  let node := Actual.observed opts child child (.obj [("version", .str "1.0.0")])
  let info := Json.obj [("version", .str "1.0.0"), ("resolved", .str "file:a.tgz"),
      ("integrity", .str "digest")]
  let decorated := Actual.decorate opts.root info node
  let stale := Actual.decorate opts.root (info.set "version" (.str "0.9.0")) node
  let conflict := Actual.decorate opts.root info {node with integrity := "other"}
  unless decorated.resolved == "file:/p/a.tgz" && decorated.integrity == "digest" &&
      stale.resolved.isEmpty && stale.integrity.isEmpty &&
      conflict.resolved.isEmpty && conflict.integrity == "other" do
    throw (IO.userError "stale or contradictory lock metadata")
  IO.println "Actual tree metadata agreement and mismatch rejection passed."

  -- load-actual.js: merge a fresh hidden lock with the live root.
  let live := Actual.observed opts "" "" (.obj [("name", .str "live")])
  let .error noHidden := Cached.build opts state live {} | throw (IO.userError "wrong lock source")
  unless noHidden.code == "ENOLOCK" && !Cached.allowed opts true do throw (IO.userError "hidden guard")
  let cached := {state with options.hidden := true}
  let .ok restored := Cached.build opts cached live locals | throw (IO.userError "hidden tree")
  unless (restored.node? "").map (·.packageName) == some "live" &&
      restored.flagsAt "lib" == {extraneous := true} do
    throw (IO.userError "hidden root or inherited flags")
  IO.println "Hidden lock gating, current root identity and inherited flags passed."

  -- load-actual.js findMissingEdges: stop at the nearest common ancestor.
  let inside := Ancestors.directories "/base/p" "/base/p/lib/a"
  let outside := Ancestors.directories "/base/p" "/base/shared/b"
  unless inside == ["/base/p/lib", "/base/p"] && outside == ["/base/shared", "/base"] &&
      (Ancestors.first (· == "/") "/base/p" "/base/shared/b").isNone do
    throw (IO.userError "ancestor lookup escaped the common path")
  unless (Ancestors.directories "/base/p" "/base/..\\neighbor/leaf").isEmpty &&
      Ancestors.directories "/base/p" "/base/..neighbor/leaf" == ["/base/..neighbor","/base"] &&
      Ancestors.directories "/other" "/base/..\\neighbor/leaf" == ["/base/..\\neighbor","/base","/"] do
    throw (IO.userError "POSIX ancestor backslash boundary")
  IO.println "Ancestor directory lookup boundaries passed."

end Tests.Graph
