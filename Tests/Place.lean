import Lean.Data.Json
import Tests.Placement
import Vnpm.Resolver.Place
import Vnpm.CLI.PeerReport

namespace Tests.Place

open Vnpm Vnpm.Graph Vnpm.Resolver Vnpm.Resolver.Place

def options (d : Json) : Vnpm.Resolver.Place.Options :=
  { force := GraphProbe.flag d "force", strict := GraphProbe.flag d "strictPeerDeps"
    legacy := GraphProbe.flag d "legacyPeerDeps"
    updateNames := (d.get "updateNames").items.filterMap Json.string?
    strategy := match d.text "installStrategy" with
      | "nested" => .nested
      | "shallow" => .shallow
      | _ => .hoisted
    conflicts := (d.get "conflicts").items.filterMap fun pair => do
      let [.str src, .str name] := pair.items | none
      return (src, name) }

def render (t : Tree) (ignored : List EdgeId) : Lean.Json :=
  Lean.Json.mkObj <| t.all.map fun n =>
    let edges := (t.edgesOut n.location).map fun e =>
      Lean.Json.arr #[.str e.kind.label, .str e.name, .str e.spec, Lean.toJson e.dest,
        Lean.toJson (e.problem.map Problem.label), .bool (ignored.contains (idOf e))]
    (n.location, Lean.Json.arr #[.str n.name, Lean.toJson ((n.pkg.get "name").string?), .str n.version,
      Lean.toJson n.link, .str n.resolved, .str n.integrity, Lean.toJson n.error.toList.length,
      Lean.toJson edges])

def conflict (root : String) (c : Conflict) : Lean.Json :=
  Lean.Json.arr #[.str "ERESOLVE", .bool c.mine, .bool c.force, .bool c.strict,
    .str (if c.edge.src.isEmpty then root else c.edge.src), .str c.edge.name, .str c.edge.kind.label,
    .str c.edge.spec, .str c.dep.name, .str c.dep.version]

def placement (p : Vnpm.Resolver.Place.Placement) : Lean.Json :=
  Lean.Json.arr #[Lean.toJson p.parent, .str (if p.detachedSource then "" else p.edge.src),
    .str p.edge.kind.label, .str p.edge.name, .str p.edge.spec, .str p.dep.version,
    Lean.toJson (p.placed.map (fun n => if p.detached then "" else n.location)),
    Lean.toJson (p.selected.map (·.decision.target)), Lean.toJson (p.selected.map (·.decision.result.label)),
    Lean.toJson ((bestSelf p.checks).map (·.decision.self.label)),
    Lean.toJson (p.needEvaluation.map fun n => [n.location, n.version]),
    Lean.toJson (p.checks.map fun c => [c.decision.target, c.decision.result.label, c.decision.self.label])]

def check (input : String) : Lean.Json := Id.run do
  let .ok d := Json.parse input | return .null
  let root := "/some/path"
  let .ok (ctx, dep) := Tests.Placement.context d root | return .null
  let opts := options d
  match Vnpm.Resolver.Place.run ctx dep opts with
  | .error (.graph e) => return TreeProbe.error e
  | .error (.peer c) =>
    return Lean.Json.arr #[conflict root c, .arr #[], .arr #[], render ctx.tree opts.conflicts]
  | .ok r =>
    return Lean.Json.arr #[.null, Lean.toJson (r.warnings.map (conflict root)),
      Lean.toJson (r.placements.map placement), render r.tree r.conflicts]

end Tests.Place

namespace Tests.Place

open Vnpm Vnpm.Graph Vnpm.Resolver

/-- node.js replace and _changePath. A link into a retained package must
    follow it, while a link within it must still reach an outside target. -/
private def moveChildren : IO Unit := do
  let opts : Graph.Options := {root := "/r", home := "/home"}
  let node := Node.create opts.root
  let dep := fun name => Json.obj [("dependencies", .obj [(name, .str "*")])]
  let old := "node_modules/FOO"
  let fresh := "node_modules/foo"
  let inner := fun base => Location.dependency base "bar"
  let child := fun base => Location.dependency (inner base) "link"
  let redirect := "node_modules/redirect"
  let neighbor := "node_modules/FOO-extra/node_modules/bar"
  let .ok t := Tree.build opts [
      node "" (dep "foo"), node old (dep "bar"), node (inner old) (dep "link"),
      Node.create opts.root (child old) (.obj []) (some "pkg/linked"), node "pkg/linked" (.obj []),
      Node.create opts.root redirect (.obj []) (some (inner old)), node neighbor (.obj [])] |
    throw (IO.userError "old slot tree")
  let .ok change := Mutation.insert t "" (node fresh (dep "bar")) false [] |
    throw (IO.userError "failed to change slot spelling")
  let tree := change.tree
  unless (tree.node? old).isNone && (tree.node? (inner old)).isNone &&
      (tree.node? (child old)).isNone && (tree.node? neighbor).isSome &&
      (tree.node? (inner fresh)).any (·.parent == some fresh) &&
      (tree.node? (child fresh)).any (fun n =>
        n.path == "/r/" ++ child fresh && n.realpath == "/r/pkg/linked") &&
      (tree.node? redirect).any (fun n =>
        n.link == some (inner fresh) && n.realpath == "/r/" ++ inner fresh) do
    throw (IO.userError "incorrect links or subtree after slot replacement")

private def checkRegistration : IO Unit := do
  let opts : Graph.Options := {root := "/r", home := "/home"}
  let node := Node.create opts.root
  let pkg := fun name => Json.obj [("name", .str name), ("version", .str "1.0.0")]
  let useHost := fun name => (pkg name).set "dependencies" (.obj [("host", .str "1")])
  let host := "node_modules/host"
  let branch := "node_modules/branch"
  let nested := branch ++ "/node_modules/a"
  let sibling := "node_modules/b"
  let after := branch ++ "/node_modules/c"
  let .ok tree := Tree.build opts [node "" (pkg "app"), node branch (pkg "branch"),
      node sibling (useHost "b"), node nested (useHost "a"), node host (pkg "host"),
      node after (useHost "c")] | throw (IO.userError "registration tree")
  let rows := PeerReport.reasons tree host none
  unless rows.map (·.src) == [nested, sibling, after] do
    throw (IO.userError "preorder at attachment followed by later consumers")
  let some explicit := rows.getLast? | throw (IO.userError "missing consumer")
  unless (PeerReport.reasons tree host (some explicit)).map (·.src) == [after] do
    throw (IO.userError "explicit witness replaced by earlier consumer")

def run : IO Unit := do
  moveChildren
  checkRegistration
  let opts : Graph.Options := {root := "/r", home := "/home"}
  let node := Node.create opts.root
  let root := node "" (.obj [("dependencies", .obj [("foo", .str "1"), ("bar", .str "1")])])
  let pkg := fun name v => Json.obj [("name", .str name), ("version", .str v)]
  let plugin := node "node_modules/foo" ((pkg "foo" "1.0.0").set "peerDependencies" (.obj [("bar", .str "2")]))
  let bar := fun version => node "node_modules/bar" (pkg "bar" version)
  let .ok tree := Tree.build opts [root, bar "1.0.0"] | throw (IO.userError "root")
  let .ok proposed := Tree.build opts [root, plugin, bar "2.0.0"] | throw (IO.userError "proposal")
  let some entry := edge? tree "" "foo" | throw (IO.userError "missing edge")
  let some dep := proposed.node? plugin.location | throw (IO.userError "missing plugin")
  let ctx : Context := {tree, proposed, entry}
  let .error (.peer failure) := Resolver.Place.run ctx dep | throw (IO.userError "expected peer conflict")
  unless failure.mine && failure.witness.map (·.dep.name) == some "bar" &&
      (tree.node? plugin.location).isNone && !(Mutation.remove tree (.ofList [""])).isOk do
    throw (IO.userError "expected peer witness, no installation and protected root")
  let .ok result := Resolver.Place.run ctx dep {force := true} | throw (IO.userError "forced placement")
  unless (result.tree.node? plugin.location).isSome && result.placements.length == 2 &&
      result.warnings.length == 1 && result.conflicts.contains (plugin.location, "bar") do
    throw (IO.userError "forced placement must retain conflict")
  let some conflict := result.warnings.head? | throw (IO.userError "missing warning")
  let explanation := Vnpm.CLI.PeerReport.explain conflict.report false 2
  unless explanation.contains "Could not resolve dependency:" &&
      explanation.contains "peer bar@\"2\" from foo@1.0.0" &&
      explanation.contains "node_modules/foo" do throw (IO.userError explanation)
  let large := String.ofList (List.replicate 25 '🍎')
  unless PeerReport.abbreviated [large, "next"] == ["..."] &&
      PeerReport.abbreviated ["before", large] == ["before", large] &&
      PeerReport.abbreviated ["x", "y"] == ["x","y"] do
    throw (IO.userError "Peer summary must count UTF-16 units and keep the last name")
  let .ok clean := Tree.build opts [root, plugin, bar "2.0.0"] | throw (IO.userError "placed tree")
  let some edge := edge? clean "" "foo" | throw (IO.userError "placed edge")
  let .ok kept := Resolver.Place.run {ctx with tree := clean, entry := edge} dep |
    throw (IO.userError "valid placement")
  unless kept.placements.length == 1 && kept.placements.all (·.checks.isEmpty) do
    throw (IO.userError "unexpected retries on a satisfied request")
  IO.println "Placement failures, root protection, forced warnings and satisfied requests passed."

end Tests.Place
