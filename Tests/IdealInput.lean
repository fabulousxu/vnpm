import Lean.Data.Json
import Tests.Ideal
import Vnpm.Runtime.Resolve

namespace Tests.IdealInput

open Vnpm Vnpm.Graph Vnpm.Resolver

def check (text : String) : IO Lean.Json := do
  let .ok d := Json.parse text | throw (IO.userError "invalid disk input")
  let opts := d.get "options"
  let home ← Std.Internal.UV.System.osHomedir
  let graph : Graph.Options := {
    root := d.text "root", home, legacyPeerDeps := GraphProbe.flag opts "legacyPeerDeps"
    global := GraphProbe.flag opts "global", installLinks := GraphProbe.flag opts "installLinks" }
  let change := {Ideal.requests d with
    workspaces := (opts.get "workspaces").items.filterMap Json.string?
    includeRoot := GraphProbe.flag opts "includeWorkspaceRoot"}
  let lock := (opts.get "lockfileVersion").render.toNat?
  let config : Runtime.IdealInput.Options := {
    graph, useLock := opts.get "packageLock" != .bool false, lock.requested := lock }
  let s := Ideal.settings d
  let load : Candidate.Fetch IO := fun q => do
    if q.spec.type == "directory" then
      let dir := q.spec.fetch?.getD ""
      let pkg := (← Runtime.normalizedAt dir).getD (.obj [])
      return .ok (if q.link then pkg else pkg.set "_resolved" (.str ("file:" ++ dir)))
    return Ideal.fetch d s q
  let notes := fun (xs : Runtime.Resolve.Notes) => xs.map fun (code, msg) => [code,msg]
  match ← Runtime.Resolve.run config s load ⟨graph.root, home⟩ change ⟨400, 64⟩ with
  | .error e => return Ideal.failed e.rejection (notes e.notes)
  | .ok solution =>
    let result := solution.result
    let engines := result.engineWarnings.map fun n => ["EBADENGINE", n.pkg.text "_id"]
    let warnings := notes solution.notes ++ Ideal.peerWarnings result.warnings ++ engines
    return Lean.Json.arr #[.null, Lean.toJson warnings, Ideal.render result]

/-- load-actual.js #transplant and build-ideal-tree.js #initTree / #resolveLinks.
    The project declares only a. The synthesized b must not give its
    dependencies priority over the requests from a. -/
private def linkedTargets : IO Unit := do
  let graph : Graph.Options := {
    root := "/p", home := "/h", linked := true
    workspaces := [("a", "/p/pkg/a"), ("b", "/p/pkg/b")]}
  let node := fun loc name dep spec =>
    Node.create graph.root loc (.obj [("name", .str name), ("version", .str "1.0.0"),
      ("dependencies", .obj [(dep, .str spec)])])
  let root := node "" "app" "a" "file:pkg/a"
  let nodes := [{root with pkg := root.pkg.set "workspaces" (.arr [.str "pkg/*"])},
                node "pkg/a" "a" "host" "^1", node "pkg/b" "b" "host" "2"]
  let .ok actual := Actual.build graph nodes (.obj []) | throw (IO.userError "actual workspace tree")
  let moved := Runtime.IdealInput.transplant actual.all
  unless moved.map Node.location == ["", "node_modules/b", "pkg/b", "pkg/a"] do
    throw (IO.userError s!"workspace attachment order {moved.map Node.location}")
  let .ok tree := Tree.build graph moved | throw (IO.userError "transplanted workspace tree")
  let config := Ideal.settings (.obj [])
  let .ok work := Resolver.Ideal.initial tree config | throw (IO.userError "initial workspace queue")
  unless Resolver.Ideal.needsVisit tree config "pkg/b" && work.pending == [""] do
    throw (IO.userError s!"premature link resolution {work.pending}")
  let delayed := {work with links := ["node_modules/b"], pending := []}
  unless (delayed.resolveLinks false).pending == ["pkg/b"] do
    throw (IO.userError "workspace target was lost")
  let .ok selected := Resolver.Ideal.initial tree {config with targets := ["pkg/b", "pkg/b"]} |
    throw (IO.userError "explicit workspace queue")
  unless selected.pending == ["", "pkg/b"] do
    throw (IO.userError s!"wrong explicit target queue {selected.pending}")

  -- #queueNamedUpdates walks incoming edges of installed nodes even
  -- when #initTree left their workspace source for #resolveLinks.
  let parent := "node_modules/host"
  let host := node parent "host" "layer" "*"
  let layer := Node.create graph.root (parent ++ "/node_modules/layer")
    (.obj [("name", .str "layer"), ("version", .str "1.0.0")])
  let .ok nested := Tree.build graph (moved ++ [host,layer]) |
    throw (IO.userError "nested workspace dependencies")
  let update := {config with targets := ["pkg/b"], placement.updateNames := ["layer"]}
  let .ok refreshed := Resolver.Ideal.initial nested update |
    throw (IO.userError "named workspace update")
  unless refreshed.pending == [parent, "", "pkg/b"] do
    throw (IO.userError s!"missing named update source {refreshed.pending}")
  let .ok globalTree := Tree.build {graph with global := true} (moved ++ [host,layer]) |
    throw (IO.userError "global tree")
  let other := {update with placement.updateNames := ["other"]}
  unless !(Resolver.Ideal.requestedVisit nested other parent) &&
      !(Resolver.Ideal.requestedVisit nested {update with targets := []} parent) &&
      !(Resolver.Ideal.requestedVisit globalTree update parent) &&
      Resolver.Ideal.requestedVisit nested {config with vulnerable := fun n => n.name == "layer"} parent do
    throw (IO.userError "wrong named or audit update scope")
  let bundle := {host with pkg := host.pkg.set "bundleDependencies" (.arr [.str "layer"])}
  let .ok bundled := Tree.build graph (moved ++ [bundle,layer]) |
    throw (IO.userError "nested bundle")
  if Resolver.Ideal.requestedVisit bundled update parent ||
      Resolver.Ideal.requestedVisit bundled {config with vulnerable := fun _ => true} parent then
    throw (IO.userError "scheduled a dependency bundled by a dependency")

private def shadowedVersion : IO Unit := do
  let opts : Graph.Options := {root := "/r", home := "/h"}
  let dep := fun spec => Json.obj [("dependencies", .obj [("kid", .str spec)])]
  let kid := fun ver => Json.obj [("name", .str "kid"), ("version", .str ver)]
  let parent := "node_modules/bar"
  let behind := Location.dependency parent "kid"
  let above := "node_modules/kid"
  let tree := fun (requested : String) (additional : List Node) =>
    Tree.build opts ([Node.create opts.root "" (.obj []), Node.create opts.root parent (dep requested),
      Node.create opts.root behind (kid "2.0.0"), Node.create opts.root above (kid "1.0.0")] ++ additional)
  let linked := Node.create opts.root "node_modules/ref" (.obj []) (some behind)
  let client := Node.create opts.root (Location.dependency parent "other") (dep "2")
  for (spec, more, expected) in [("1", [], above), ("*", [], behind), ("3", [], behind),
      ("1", [linked], behind), ("1", [client], behind)] do
    let .ok t := tree spec more | throw (IO.userError "nested version fixture")
    let .ok next := Resolver.Ideal.Shadow.repair t parent "kid" |
      throw (IO.userError "failed to check shadowed version")
    unless (edge? next parent "kid").bind Edge.dest == some expected &&
        next.nodes.contains behind == (expected == behind) do
      throw (IO.userError s!"wrong resolution of {spec} with {more.map Node.location}")

/-- A parent just added to the project can start using an existing
    package which was unreachable during Arborist's #initTree. -/
private def inheritedChild : IO Unit := do
  let opts : Graph.Options := {root := "/r", home := "/h"}
  let s := {Ideal.settings (.obj []) with loaded := true}
  let dep := fun field name => Json.obj [(field, .obj [(name, .str "1")])]
  let node := Node.create opts.root
  let pkg := fun name => Json.obj [("name", .str name), ("version", .str "1.0.0")]
  let child := "node_modules/child"
  let top := "node_modules/parent"
  let parent := node top ((pkg "parent").set "dependencies" (.obj [("child",.str "1")]))
  for (field, active, repair) in [("dependencies", true, true), ("peerDependencies", true, true),
      ("optionalDependencies", true, false), ("dependencies", false, false)] do
    let root := if active then dep "dependencies" "parent" else .obj []
    let reused := (pkg "child").set field (.obj [("missing", .str "1")])
    let .ok t := Tree.build opts [node "" root, parent, node child reused] |
      throw (IO.userError "inherited child fixture")
    let w : Resolver.Ideal.Work := {tree := t, changed := true, seen := .ofList ["",top]}
    let .ok next := w.nextStep s | throw (IO.userError "late reachability")
    unless next.map (·.1.location) == (if repair then some child else none) do
      throw (IO.userError s!"unexpected inherited child selection for {field} active={active}")
    if let some (_, rest) := next then
      let .ok none := rest.nextStep s | throw (IO.userError "inherited request repeated")
    let .ok none := ({w with changed := false} : Resolver.Ideal.Work).nextStep s |
      throw (IO.userError "unchanged inventory was revisited")

/-- The child of a retained provider can itself face an incompatible
    optional peer. A cycle and an unrelated peer must not keep all siblings. -/
private def optionalFallback : IO Unit := do
  let opts : Graph.Options := {root := "/r", home := "/h"}
  let pkg := fun name version => Json.obj [("name", .str name), ("version", .str version)]
  let peer := fun (p : Json) name =>
    (p.set "peerDependencies" (.obj [(name, .str "2")])).set "peerDependenciesMeta"
      (.obj [(name, .obj [("optional", .bool true)])])
  let parent := "node_modules/parent"
  let inner := Location.dependency parent
  let node := Node.create opts.root
  let nested := fun name p => node (inner name) p
  let depends := fun (p : Json) name v => p.set "dependencies" (.obj [(name, .str v)])
  for (outer, localVersion, conflict, keep) in
      [("", "2.0.0", false, false), ("2.0.0", "2.0.0", false, false),
       ("1.0.0", "2.0.0", true, false), ("1.0.0", "2.0.0", false, true),
       ("1.0.0", "3.0.0", false, false)] do
    let root := Json.obj [("dependencies", .obj ([("parent", .str "1"), ("tool", .str "1")] ++
      if outer.isEmpty then [] else [("host", .str "*")]))]
    let nodes := [node "" root, node parent (depends (pkg "parent" "1.0.0") "plugin" "1"),
      node "node_modules/tool" (pkg "tool" "1.0.0"),
      nested "plugin" (peer (pkg "plugin" "1.0.0") "host"),
      nested "host" (depends (pkg "host" localVersion) "helper" "1"),
      nested "helper" (peer (depends (pkg "helper" "1.0.0") "host" "*") "tool"),
      nested "tool" (peer (pkg "tool" "2.0.0") "spare"),
      nested "spare" (pkg "spare" "2.0.0"), nested "unused" (pkg "unused" "1.0.0")]
    let nodes := if outer.isEmpty then nodes else node "node_modules/host" (pkg "host" outer) :: nodes
    let .ok tree := Tree.build opts nodes | throw (IO.userError "optional peer fixture")
    let conflicts := if conflict then [(inner "plugin", "host")] else []
    let w : Resolver.Ideal.Work := {tree, changed := true, conflicts}
    let s := {Ideal.settings (.obj []) with loaded := true}
    match Resolver.Ideal.finish w s with
    | .error (.invalid req) =>
      unless localVersion == "3.0.0" && req.owner.location == inner "plugin" &&
          req.dependency.name == "host" do throw (IO.userError "wrong optional peer rejection")
    | .error e => throw (IO.userError e.reason.message)
    | .ok result =>
      if localVersion == "3.0.0" then throw (IO.userError "invalid provider accepted")
      for name in ["host", "helper", "tool", "spare", "unused"] do
        let wanted := keep && ["host", "helper", "tool"].contains name
        unless result.tree.nodes.contains (inner name) == wanted do
          throw (IO.userError s!"unexpected {name} after optional peer prune ({outer}, {conflict})")

/-- build-ideal-tree.js visits broken edges before applying rm. A
    detached declaration can still share a physical provider with a keeper. -/
private def beforeRemoval : IO Unit := do
  let opts : Graph.Options := {root := "/r", home := "/h"}
  let node := Node.create opts.root
  let loc := "node_modules/owner"
  let owner := node loc (.obj [("dependencies", .obj [("host", .str "2")])])
  let stale := node "node_modules/unused" owner.pkg
  let root := node "" (.obj [("dependencies", .obj [("owner", .str "1")])])
  let newRoot := node "" (.obj [])
  let .ok prior := Tree.build opts [root, owner, stale] | throw (IO.userError "original inventory")
  let .ok current := Tree.build opts [newRoot, owner, stale] | throw (IO.userError "edited inventory")
  let s := {Ideal.settings (.obj []) with requested := true}
  let .ok initial := Resolver.Ideal.initial current s prior | throw (IO.userError "before rm")
  unless initial.pending == [loc, ""] && (initial.tree.edgesOut "").isEmpty do
    throw (IO.userError s!"wrong queued owners after rm {initial.pending}")
  let .ok absent := Tree.build opts [newRoot, stale] | throw (IO.userError "inventory after removal")
  let .ok pruned := Resolver.Ideal.initial absent s prior | throw (IO.userError "after rm")
  let .ok detached := Resolver.Ideal.initial current s | throw (IO.userError "without rm")
  unless pruned.pending == [""] && detached.pending == [""] do
    throw (IO.userError "visited a removed or initially unreachable owner")

def run : IO Unit := do
  beforeRemoval
  optionalFallback
  inheritedChild
  shadowedVersion
  linkedTargets
  let .error e := Runtime.Global.validate {} | throw (IO.userError "missing global request accepted")
  unless e.message == "global requires add, rm, or update option" do throw (IO.userError e.message)
  let .error e := Runtime.Global.validate {add := ["a"], workspaces := ["w"]} |
    throw (IO.userError "accepted global workspace selection")
  unless e.message == "Cannot operate on workspaces in global mode" do throw (IO.userError e.message)
  let path := "/prefix/lib/node_modules/@scope/a"
  unless Runtime.Global.request path (some "../../../src") == "file:/prefix/src" &&
      Runtime.Global.request path none == "*" do throw (IO.userError "incorrect global update request")
  let graph : Graph.Options := { root := "/app", home := "/home/u" }
  let cfg : Runtime.IdealInput.Options := {graph}
  let disabled := {cfg with useLock := false}
  unless Runtime.IdealInput.source cfg {} true == .virtual &&
      Runtime.IdealInput.source disabled {} true == .empty &&
      Runtime.IdealInput.source disabled {} false == .actual &&
      Runtime.IdealInput.source cfg {updateAll := true} true == .empty do
    throw (IO.userError "incorrect initial tree")
  let .ok t := Tree.build graph [Node.create graph.root "" (.obj []),
      Node.create graph.root "node_modules/b" (.obj [("version", .str "2.1.0")])] |
    throw (IO.userError "test tree")
  -- load-actual.js keeps a hidden lock's flags when re-rooting. A
  -- mutation resets them, while prune alone honors the stored flag.
  let installed := "node_modules/b"
  let work : Resolver.Ideal.Work := {tree := t}
  let s := {Ideal.settings (.obj []) with
    loaded := true, pruneAll := true
    transplanted := some (({} : Graph.Map Flags).insert installed {})}
  for (changed, cfg, keep) in [(false, s, true), (true, s, false),
      (false, {s with loaded := false}, false), (false, {s with transplanted := none}, false),
      (false, {s with transplanted := some (({} : Graph.Map Flags).insert installed {extraneous := true})}, false)] do
    let .ok pruned := Resolver.Ideal.finishTree {work with changed} cfg |
      throw (IO.userError "hidden lock pruning error")
    unless (pruned.node? installed).isSome == keep do
      throw (IO.userError "incorrect transplant flags")
  let fetch : Candidate.Fetch IO := fun _ => throw (IO.userError "unexpected old lock request")
  for version in [2, 3, 4] do
    let data := Json.obj [("lockfileVersion", .num version)]
    let .ok state := Lockfile.load {} {data, loaded := true} | throw (IO.userError "test lock")
    let .ok r ← (Inflate.run fetch t state).run | throw (IO.userError "unexpected modern lock error")
    unless r.warnings.isEmpty && r.tree.order == t.order do throw (IO.userError "modern tree changed")
  let .ok old := Lockfile.load {} {loaded := true} | throw (IO.userError "legacy lock")
  let .ok r ← (Inflate.run (fun _ => pure (.error ⟨"E404", "no metadata"⟩)) t old).run |
    throw (IO.userError "legacy failure lost tree")
  unless r.warnings.getLast? == some ("ancient lockfile", "Could not fetch metadata for b@2.1.0 no metadata") &&
      (r.tree.node? "node_modules/b").any (·.version == "2.1.0") do
    throw (IO.userError "legacy metadata failure not retained")
  -- build-ideal-tree.js #inflateAncientLockfile and RegistryFetcher.manifest.
  let ctx : Package.Spec.Context := ⟨graph.root, graph.home⟩
  let address := "https://repo.invalid/cdn/alias-1.0.0.tgz"
  let nested := Json.obj [("version", .str "npm:@s/leaf@2.1.0"),("resolved",.str address)]
  let parent := Json.obj [("version", .str "1.0.0"),("dependencies", .obj [("alias",nested)])]
  let top := Json.obj [("dependencies",.obj [("@s/pkg",parent),("alias",.obj [("version",.str "1")])])]
  let path := "node_modules/@s/pkg/node_modules/alias"
  let .ok index := Lockfile.Legacy.expand ctx "" none top {} 15 true |
    throw (IO.userError "old lock expansion")
  let some info := index.lookup path | throw (IO.userError "missing nested slot")
  let oldNode := {Virtual.node graph path info with integrity := "sha512-YQ=="}
  let name := Inflate.requestName oldNode
  let ver := Inflate.wanted oldNode
  unless name == "@s/leaf" && ver == "2.1.0" && oldNode.name == "alias" && oldNode.resolved == address &&
      (Lockfile.Legacy.pin? ctx "alias" (nested.set "version" (.str "npm:leaf@*")) info).isNone &&
      (Lockfile.Legacy.pin? ctx "alias" nested (info.set "link" (.bool true))).isNone &&
      (Lockfile.Legacy.pin? ctx "alias" nested (info.set "resolved" (.str "file:pkg"))).isNone &&
      (index.lookup "node_modules/alias").any (fun e => e.text "name" != name) do
    throw (IO.userError "old lock alias request")
  let .ok spec := Package.Spec.resolve ctx name ver | throw (IO.userError "old lock alias")
  let pkg := Json.obj [("name",.str name),("version",.str ver),("_integrity",.str "sha512-Yg=="),
    ("dependencies",.obj [("added",.str "1")])]
  let (next,err) := Inflate.recover oldNode spec (.ok pkg)
  unless err.map (·.code) == some "EINTEGRITY" && next.pkg == oldNode.pkg &&
      next.packageName == "@s/leaf" && next.name == "alias" && next.version == "2.1.0" do
    throw (IO.userError "incompatible old archive acquired dependencies")
  for digest in ["sha512-YQ==", "sha1-Yg==", ""] do
    let (updated,error) := Inflate.recover oldNode spec (.ok (pkg.set "_integrity" (.str digest)))
    unless error.isNone && updated.integrity == oldNode.integrity &&
        updated.pkg.text "_id" == "@s/leaf@2.1.0" && (updated.pkg.get "dependencies").text "added" == "1" do
      throw (IO.userError "compatible supplemental metadata was lost")
  let (bad,err) := Inflate.recover oldNode spec (.ok (pkg.set "name" (.str "alias")))
  unless err.map (·.code) == some "EINVALIDPACKAGENAME" && bad.pkg == oldNode.pkg do
    throw (IO.userError "mismatched supplemental name")
  IO.println "Initial tree sources, modern no-fetch and old metadata failure passed."

end Tests.IdealInput
