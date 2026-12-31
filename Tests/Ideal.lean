import Lean.Data.Json
import Vnpm.Resolver.Ideal
import Vnpm.Resolver.Requests
import Vnpm.Registry.Manifest
import Tests.TreeProbe

namespace Tests.Ideal

open Vnpm Vnpm.Graph Vnpm.Resolver

def settings (d : Json) : Settings :=
  let opts := d.get "options"
  let flag := GraphProbe.flag opts
  let placement : Place.Options := {
    force := flag "force", strict := flag "strictPeerDeps", legacy := flag "legacyPeerDeps",
    strategy := if flag "global" then .shallow else match opts.text "installStrategy" with
      | "shallow" => .shallow
      | "nested" => .nested
      | _ => .hoisted }
  { placement, preferDedupe := flag "preferDedupe", follow := flag "follow"
    save := opts.get "save" != .bool false, prune := opts.get "prune" != .bool false
    omitted := (opts.get "omit").items.filterMap Json.string?, engineStrict := flag "engineStrict"
    host := ⟨"linux", "x64", "glibc"⟩, node := "v24.3.0", npm := "12.2.3"
    target := ⟨opts.text "os" "linux", opts.text "cpu" "x64", opts.text "libc" "glibc"⟩ }

def initial (d : Json) : Except Graph.Error Tree := do
  let options := d.get "options"
  let cfg := Json.obj [("nodes", (d.get "nodes").set "" (d.get "pkg")),
    ("legacy", options.get "legacyPeerDeps"), ("install", options.get "installLinks"),
    ("ws", d.get "ws"), ("links", d.get "links")]
  TreeProbe.assemble cfg (d.text "root")

def requests (d : Json) : Requests.Change :=
  let r := d.get "requests"
  { add := (r.get "add").items.filterMap Json.string?
    remove := (r.get "rm").items.filterMap Json.string?
    updateAll := GraphProbe.flag r "update"
    update := (r.get "update").items.filterMap Json.string?
    saveType := Package.Dependencies.SaveType.parse? (r.text "saveType")
    saveBundle := GraphProbe.flag r "saveBundle" }

def fetch (d : Json) (s : Settings) (q : Candidate.Request) : Id (Except Graph.Error Json) := Id.run do
  let some (target, _) := q.spec.registryTarget? | do
    let some path := q.spec.fetch? | return .error ⟨"", "not a file"⟩
    let loc := Config.Path.relative (d.text "root") path
    let doc := ((d.get "nodes").get loc (.obj []))
    return .ok (if q.link then doc else doc.set "_resolved" (.str ("file:" ++ path)))
  let name := target.name.getD ""
  let some doc := (d.get "registry").get? name | return .error ⟨"E404", "missing " ++ name⟩
  let opts : Registry.Pick.Options := {node := s.node, npm := s.npm}
  return (Registry.Manifest.select target doc opts).mapError fun e => ⟨e.code, e.message⟩

def render (r : Resolver.Ideal.Result) : Lean.Json :=
  let t := r.tree
  Lean.Json.mkObj <| t.all.map fun n =>
    let f := t.flagsAt n.location
    let edges := (t.edgesOut n.location).map fun e =>
      Lean.Json.arr #[.str e.kind.label, .str e.name, .str e.spec, .str e.rawSpec, Lean.toJson e.dest,
        Lean.toJson (e.problem.map Problem.label), .bool (r.checked.scope.conflicts.contains (idOf e))]
    let flags := [f.extraneous,f.dev,f.optional,f.devOptional,f.peer,n.workspace,n.overridden]
    let fields := ["dependencies", "optionalDependencies", "peerDependencies", "peerDependenciesMeta",
      "devDependencies", "bundleDependencies"]
    let values := fields.map fun k => (n.pkg.get? k).map (fun value => value.render)
    (n.location, Lean.Json.arr #[.str n.name, .str n.packageName, .str n.version, Lean.toJson n.link,
      .str n.resolved, .str n.integrity, Lean.toJson (n.error.toList.map (·.code)),
      .bool (r.inert.contains n.location), Lean.toJson flags, Lean.toJson edges, Lean.toJson values,
      .str (n.extensionApplied.getD .null).render])

def peerWarnings (warnings : List Place.Conflict) :=
  warnings.map fun c => ["ERESOLVE", c.edge.name, c.edge.spec]

def failed (problem : Resolver.Ideal.Rejection) (notes : List (List String) := [])
    (pkgId : Option String := none) : Lean.Json :=
  let e := problem.error
  let error := e.reason
  let edge := match e with
    | .peer c => some c.edge
    | .placement c => some c.edge
    | _ => none
  let pkg := match e with
    | .package f => if ["EBADENGINE","EBADPLATFORM"].contains error.code then
      f.node.map (fun (n : Node) => n.pkg.text "_id") else pkgId
    | _ => pkgId
  let warnings := match e with
    | .package f => f.warnings.map (fun (n : Node) => ["EBADENGINE", n.pkg.text "_id"])
    | _ => []
  let detail := edge.map fun d => [d.kind.label, d.name, d.spec]
  Lean.Json.arr #[.arr #[.str error.code, .str error.message, Lean.toJson detail, Lean.toJson pkg],
    Lean.toJson (notes ++ peerWarnings problem.warnings ++ warnings), .null]

def check (text : String) : Lean.Json := Id.run do
  let .ok d := Json.parse text | return .null
  let s := settings d
  let .ok t := initial d | return .null
  let prepared := (Requests.prepare (fetch d s) t s ⟨t.opts.root,t.opts.home⟩ (requests d)).run
  let .ok p := prepared | do
    let .error e := prepared | return .null
    return failed {error := .graph e}
  let notes := p.warnings.map fun note => ["idealTree", note]
  match (Resolver.Ideal.run p.tree p.settings (fetch d p.settings) ⟨400, 64⟩
      (beforeEdit := (requests d).beforeEdit s t)).run with
  | .error e => return failed e notes
  | .ok result =>
    let peers := peerWarnings result.warnings
    let engines := result.engineWarnings.map fun n => ["EBADENGINE", n.pkg.text "_id"]
    return Lean.Json.arr #[.null, Lean.toJson (notes ++ peers ++ engines), render result]

end Tests.Ideal

namespace Tests.Ideal

open Vnpm Vnpm.Graph Vnpm.Resolver

/-- build-ideal-tree.js: visit shallow nodes first, skip absent and already
    visited slots and preserve the input order when the ranking keys tie. -/
private def checkQueue : IO Unit := do
  let names := ["node_modules/z", "node_modules/A", "node_modules/a",
                "node_modules/z/node_modules/b", "packages/child", ""]
  let records := names.map fun loc => Node.create "/p" loc (.obj [])
  let .ok t := Tree.build {root := "/p", home := "/h"} records |
    throw (IO.userError "queue tree")
  let some item := t.node? "node_modules/a" | throw (IO.userError "missing queue slot")
  let sample := {item with name := "same-rank"} :: t.all
  let mut keys : PathKeys := {}
  for a in sample do
    for b in sample do
      for c in sample do
        let queue := [a,b,c]
        unless (orderNodes t queue).map (·.name) == (queue.mergeSort (before t)).map (·.name) do
          throw (IO.userError "depth, case or stable tie ordering changed")
        let (cached, updated) := orderCached t queue keys
        unless cached.map (·.name) == (queue.mergeSort (before t)).map (·.name) &&
            queue.all (fun node => updated.contains node.path) do
          throw (IO.userError "cached queue lost a key or rank")
        keys := updated
  unless keys.size == names.length do throw (IO.userError "queue retained duplicate path keys")
  let some nested := t.node? "node_modules/z/node_modules/b" | throw (IO.userError "missing b")
  let .ok lifted := Tree.build t.opts (records.filter (·.location != "node_modules/z")) |
    throw (IO.userError "tree without z")
  let some live := lifted.node? nested.location | throw (IO.userError "missing lifted b")
  let (now, same) := orderCached lifted [item,live] keys
  unless nested.path == live.path && depth t nested == 2 && depth lifted live == 0 &&
      now.map (·.location) == [live.location,item.location] && same.size == names.length do
    throw (IO.userError "cached a stale physical depth")
  let moved := {item with path := "/other/東京/ä", name := "moved"}
  let other := {item with path := "/other/東京/Á", name := "other"}
  let mixed := [moved,item,other,moved]
  let (changed, expanded) := orderCached t mixed same
  unless expanded.size == names.length + 2 && expanded.contains moved.path &&
      expanded.contains item.path && expanded.contains other.path &&
      changed.map (·.name) == (mixed.mergeSort (before t)).map (·.name) do
    throw (IO.userError "stale queue key after moving a package")
  let work : Resolver.Ideal.Work :=
    {tree := t, pending := "removed" :: names, seen := .ofList ["", "node_modules/A"]}
  let some (head,rest) := work.next? false | throw (IO.userError "empty queue")
  unless head.location == "packages/child" && rest.seen.contains head.location &&
      rest.pending == ["node_modules/a","node_modules/z","node_modules/z/node_modules/b"] do
    throw (IO.userError "queue parent depth and pending remainder")
  unless rest.pathKeys.size == 4 && rest.pathKeys.contains head.path &&
      !rest.pathKeys.contains "/p/node_modules/A" do
    throw (IO.userError "skipped entry inserted into queue cache")
  let some (second, next) := rest.next? false | throw (IO.userError "missing second visit")
  unless second.location == item.location && next.pathKeys.size == 4 do
    throw (IO.userError "lost cached keys across visits")
  if (Resolver.Ideal.Work.next? {tree := t, pending := ["missing"]} true).isSome then
    throw (IO.userError "missing queue entry returned")

/-- arborist/build-ideal-tree.js: reuse the virtual root within one visit.
    Siblings must not inherit ordinary placements from each other. -/
private def checkProposals : IO Unit := do
  let opts : Graph.Options := {root := "/p", home := "/h"}
  let pkg := Json.obj [("dependencies",.obj [("a",.str "*"),("b",.str "*")])]
  let .ok tree := Tree.build opts [Node.create opts.root "" pkg] |
    throw (IO.userError "candidate source tree")
  let some src := tree.node? "" | throw (IO.userError "source node")
  let [a,b] := tree.edgesOut "" | throw (IO.userError "source edges")
  let env : Candidate.Environment := {tree, settings := settings (.obj [])}
  let calls ← IO.mkRef #[]
  let fetcher : Candidate.Fetch IO := fun q => do
    let name := q.spec.request.name.getD ""
    calls.modify (·.push name)
    return .ok (.obj [("name",.str name), ("version",.str "1.0.0")])
  let provider : Candidate.Provider IO := ⟨fetcher,ModuleRules.skip⟩
  let fresh := Candidate.seed env src
  let .ok first ← (Candidate.propose env provider src a none 8 fresh).run |
    throw (IO.userError "first candidate")
  let .ok second ← (Candidate.propose env provider src b (some first.group) 8 fresh).run |
    throw (IO.userError "second candidate")
  unless (child? first.group.tree "" "a").isSome && (child? first.group.tree "" "b").isNone &&
      (child? second.group.tree "" "a").isNone && (child? second.group.tree "" "b").isSome do
    throw (IO.userError "ordinary candidate leaked into a sibling")
  let optional := {a with kind := .peerOptional}
  let actual := {env with tree := first.group.tree}
  let .ok existing ← (Candidate.propose actual provider src optional none 8).run |
    throw (IO.userError "hoistable optional peer")
  unless existing.dep.name == "a" && existing.reusableGroup.isNone && first.reusableGroup.isSome do
    throw (IO.userError "real inventory must not replace the virtual group")
  let invalid := {src with pkg := pkg.set "dependencies" (.obj [("bad",.bool true)])}
  let failed := Candidate.seed env invalid
  for kind in [Kind.peer,.peerOptional] do
    let .ok kept := failed.select kind (some first.group) |
      throw (IO.userError "peer lost its group")
    unless (child? kept.tree "" "a").isSome do throw (IO.userError "missing peer")
  let .ok again ← (Candidate.propose env provider invalid a (some first.group) 8 failed).run |
    throw (IO.userError "reusable package must precede source construction")
  let .error (.graph err) ← (Candidate.propose env provider invalid b (some first.group) 8 failed).run |
    throw (IO.userError "missing source error")
  unless again.dep.name == "a" && err.message == "must provide string spec" &&
      (← calls.get) == #["a","b"] do throw (IO.userError "candidate fetch order or error")

private def checkLocalEdges : IO Unit := do
  let s := settings (.obj [])
  let child := Json.obj [("name",.str "child"),("version",.str "1.0.0")]
  let entry := fun name dest => Json.obj [("name",.str name),("version",.str "1.0.0"),
    ("dependencies",.obj [("child",.str ("file:../" ++ dest))])]
  let pkg := Json.obj [("name",.str "app"),("dependencies",.obj
    [("p0",.str "file:p0"),("p1",.str "file:p1"),("p2",.str "file:p2")])]
  for nested in [false,true] do
    let links := [("node_modules/child",Json.str "members/a"),("node_modules/p0",.str "p0"),
                  ("node_modules/p1",.str "p1"),("node_modules/p2",.str "p2")]
    let nodes := [("members/a",child),("members/b",child),("members/c",child),
      ("p0",entry "p0" "members/a"),("p1",entry "p1" "members/b"),("p2",entry "p2" "members/c")]
    let extra := if nested then
        [("p1/node_modules/child",Json.str "members/b"),("p2/node_modules/child",.str "members/c")]
      else []
    let .ok tree := initial (.obj [("root",.str "/project"),("pkg",pkg),
      ("nodes",.obj nodes),("links",.obj (links ++ extra))]) |
      throw (IO.userError "local link tree")
    let work : Ideal.Work := {tree}
    let .ok final := Ideal.finishTree work s | throw (IO.userError "local flags")
    let scope : Verify.Scope := ⟨final,s,{},[]⟩
    let bad := scope.violations.map fun r => (r.owner.location, r.dependency.name)
    if nested then
      unless bad.isEmpty && (Ideal.finish work s).toOption.isSome do
        throw (IO.userError s!"valid distinct links rejected {bad}")
    else
      unless bad == [("p1","child"),("p2","child")] do
        throw (IO.userError s!"unreported file edges {bad}")
      let .error (.invalid r) := Ideal.finish work s | throw (IO.userError "invalid links accepted")
      unless r.owner.location == "p1" && r.dependency.name == "child" do
        throw (IO.userError "out-of-order failure")

/-- workspaces/arborist/lib/{edge,arborist/build-ideal-tree}.js:
    the parent and a virtual peer can resolve the same $ reference to
    different versions. Strict mode must stop before reification. -/
private def checkVirtualScope : IO Unit := do
  let .ok data := Json.parse r#"{
    "root":"/project",
    "pkg":{"name":"app","version":"1.0.0","dependencies":{"layer":"1","host":"1"},
           "overrides":{"layer":{"host":"$host"}}},
    "registry":{
      "layer":{"name":"layer","dist-tags":{"latest":"1.1.0"},"versions":{
        "1.1.0":{"name":"layer","version":"1.1.0","dependencies":{"host":"2","addon":"2"}}}},
      "addon":{"name":"addon","dist-tags":{"latest":"2.0.0"},"versions":{
        "2.0.0":{"name":"addon","version":"2.0.0","peerDependencies":{"host":"^2.0.0"}}}},
      "host":{"name":"host","dist-tags":{"latest":"2.0.0"},"versions":{
        "1.2.0":{"name":"host","version":"1.2.0"},"2.0.0":{"name":"host","version":"2.0.0"}}}
    }}"# | throw (IO.userError "virtual peer registry")
  for force in [false, true] do
    let d := data.set "options" (.obj [("strictPeerDeps", .bool true), ("force", .bool force)])
    let s := settings d
    let .ok tree := initial d | throw (IO.userError "virtual peer root")
    let .ok p := (Requests.prepare (fetch d s) tree s ⟨tree.opts.root, tree.opts.home⟩ (requests d)).run |
      throw (IO.userError "virtual peer requests")
    let outcome := (Resolver.Ideal.run p.tree p.settings (fetch d p.settings)
      (beforeEdit := (requests d).beforeEdit s tree)).run
    if force then
      let .ok final := outcome | throw (IO.userError "forced override failed")
      unless ((final.tree.node? "node_modules/host").map (·.version)) == some "1.2.0" do
        throw (IO.userError "overrode host using the wrong package")
    else
      let .error failed := outcome | throw (IO.userError "strict peer mismatch accepted")
      let .peer conflict := failed.error | throw (IO.userError "expected peer group rejection")
      unless conflict.source.name == "layer" && conflict.current.version == "1.2.0" &&
          conflict.edge.rawSpec == "^2.0.0" && conflict.edge.spec == "2" &&
          (conflict.parent.map (·.spec)) == some "1" do
        throw (IO.userError "peer source, override or original constraint lost")

/-- place-dep.js pruneForReplacement can detach its own replacement.
    Keep required incoming edges and place the other host below the alias. -/
private def checkAliasTarget : IO Unit := do
  let .ok d := Json.parse r#"{
    "root":"/project", "pkg":{"name":"app","dependencies":{"host":"1"}},
    "nodes":{"node_modules/host":{"name":"host","version":"1.2.0"}},
    "requests":{"add":["host@npm:leaf@1"]},
    "registry":{
      "leaf":{"name":"leaf","dist-tags":{"latest":"1.0.0"},"versions":{
        "1.0.0":{"name":"leaf","version":"1.0.0","dependencies":{"host":"2"}}}},
      "host":{"name":"host","dist-tags":{"latest":"2.0.0"},"versions":{
        "2.0.0":{"name":"host","version":"2.0.0"}}}
    }}"# | throw (IO.userError "alias replacement registry")
  let s := settings d
  let .ok tree := initial d | throw (IO.userError "previous host")
  let .ok request := (Requests.prepare (fetch d s) tree s ⟨tree.opts.root, tree.opts.home⟩ (requests d)).run |
    throw (IO.userError "alias request")
  let .ok result := (Resolver.Ideal.run request.tree request.settings (fetch d s)
      (beforeEdit := (requests d).beforeEdit s tree)).run |
    throw (IO.userError "replacement lost a required dependency")
  let loc := "node_modules/host"
  let nested := loc ++ "/node_modules/host"
  unless (result.tree.node? loc).any (fun n => n.packageName == "leaf" && n.version == "1.0.0") &&
      (result.tree.node? nested).any (fun n => n.packageName == "host" && n.version == "2.0.0") &&
      (edge? result.tree "" "host").bind Edge.dest == some loc &&
      (edge? result.tree loc "host").bind Edge.dest == some nested do
    throw (IO.userError "wrong nested alias target")

/-- place-dep.js pruneForReplacement and install.js #8726. A former
    dependency becomes an optional peer user of the new version. -/
private def checkDisplaced : IO Unit := do
  let .ok d := Json.parse r#"{
    "root":"/project","options":{"save":true},
    "pkg":{"name":"app","dependencies":{"addon":"1","consumer":"1"}},
    "registry":{
      "addon":{"name":"addon","dist-tags":{"latest":"1.0.0"},"versions":{
        "1.0.0":{"name":"addon","version":"1.0.0","peerDependencies":{"host":"1"},
          "peerDependenciesMeta":{"host":{"optional":true}}}}},
      "consumer":{"name":"consumer","dist-tags":{"latest":"1.0.0"},"versions":{
        "1.0.0":{"name":"consumer","version":"1.0.0","dependencies":{"host":"2"}}}},
      "host":{"name":"host","dist-tags":{"latest":"2.0.0"},"versions":{
        "1.0.0":{"name":"host","version":"1.0.0","dependencies":{"helper":"1"}},
        "2.0.0":{"name":"host","version":"2.0.0","dependencies":{"addon":"1"}}}},
      "helper":{"name":"helper","dist-tags":{"latest":"1.0.0"},"versions":{
        "1.0.0":{"name":"helper","version":"1.0.0"}}}
    }}"# | throw (IO.userError "displaced peer registry")
  let .ok tree := initial d | throw (IO.userError "displaced peer root")
  let opts := settings d
  let user := "node_modules/consumer"
  let host := "node_modules/host"
  let nested := user ++ "/" ++ host
  for prune in [true,false] do
    let s := {opts with prune}
    let .ok result := (Resolver.Ideal.run tree s (fetch d s)).run |
      throw (IO.userError "displaced dependency was not revisited")
    let t := result.tree
    unless (edge? t user "host").bind Edge.dest == some nested &&
        (t.node? nested).any (·.version == "2.0.0") &&
        (edge? t nested "addon").bind Edge.dest == some "node_modules/addon" &&
        (t.node? host).isSome == !prune && (t.node? "node_modules/helper").isSome == !prune do
      throw (IO.userError "unexpected scope of deferred pruning")

def run : IO Unit := do
  checkDisplaced
  checkAliasTarget
  checkVirtualScope
  checkLocalEdges
  checkQueue
  checkProposals
  let base := Json.obj [("root", .str "/project")]
  let pkg := Json.obj [("name", .str "app"), ("dependencies", .obj [("a", .str "1")])]
  let d := base.set "pkg" pkg
  let .ok tree := initial d | throw (IO.userError "ideal root")
  let s := settings d
  let fetcher : Candidate.Fetch Id := fun q => Id.run do
    let some name := q.spec.request.name | return .error ⟨"", "missing package name"⟩
    let doc := Json.obj [("name", .str name), ("version", .str "1.0.0")]
    let other := if name == "a" then "b" else "a"
    return .ok (doc.set "peerDependencies" (.obj [(other, .str "1")]))
  let .ok placed := (Resolver.Ideal.run tree s fetcher).run |
    throw (IO.userError "peer cycle did not converge")
  unless placed.tree.nodes.size == 3 && placed.checked.exceptions.isEmpty &&
      placed.tree.all.all (fun n => (placed.tree.edgesOut n.location).all (·.problem.isNone)) do
    throw (IO.userError "expected two reachable installed peers")
  for limit in [Resolver.Ideal.Limits.mk 0 32, ⟨50, 1⟩] do
    let .error e := (Resolver.Ideal.run tree s fetcher limit).run |
      throw (IO.userError "unexpected success at resolution limit")
    unless e.error.reason.code == "ERESOLVELIMIT" do throw (IO.userError "limit diagnosis")
  let .error failed := (Resolver.Ideal.run tree s (fetch d s)).run |
    throw (IO.userError "accepted missing required manifest")
  unless failed.error.reason.code == "E404" do throw (IO.userError "manifest error lost")
  let .ok again := (Resolver.Ideal.run placed.tree {s with loaded := true} (fetch d s)).run |
    throw (IO.userError "reloading solved tree required unnecessary manifest")
  unless !again.changed && render again == render placed do throw (IO.userError "ideal tree not stable")
  IO.println "Ideal peer cycle, finite limits, required failure and stable reload passed."

end Tests.Ideal
