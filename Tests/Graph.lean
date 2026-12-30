import Vnpm.Data.Object
import Vnpm.Resolver.Relations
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

/-- Exercise case folding, preservation of all fields, and moves on either side
    of a workspace registration (arborist/test/node.js, edge.js). -/
private def checkAssembly : IO Unit := do
  let choices : List Dependency := [
    ⟨"a", "1", .prod, some "^2", none, ⟨_,rfl⟩⟩, ⟨"B", "*", .optional, none, none, ⟨_,rfl⟩⟩,
    ⟨"A", "2", .dev, none, some "^1", ⟨_,rfl⟩⟩, ⟨"b", "file:lib", .workspace, none, none, ⟨_,rfl⟩⟩,
    ⟨"a", "file:first", .workspace, none, none, ⟨_,rfl⟩⟩, ⟨"A", "file:last", .workspace, none, none, ⟨_,rfl⟩⟩,
    ⟨"@x/C", "^3", .peer, none, none, ⟨_,rfl⟩⟩, ⟨"@X/c", "^4", .peerOptional, some "*", none, ⟨_,rfl⟩⟩]
  let mut rows : List (List Dependency) := [[]]
  for depth in [:6] do
    for ds in rows do
      unless Dependency.assemble ds == ds.foldl Dependency.attach [] do
        throw (IO.userError s!"dependency order changed for {repr ds}")
    if depth < 5 then rows := rows.flatMap (fun ds => choices.map (· :: ds))

/-- load-actual.js and build-ideal-tree.js: reparenting, links, global
    tops and stale parents after pruning use the current inventory. -/
private def checkDirectoryCache : IO Unit := do
  let opts : Graph.Options := {root := "/project", home := "/home"}
  let make := fun loc => Node.create opts.root loc (.obj [])
  let top := "node_modules/@scope/parent"
  let sub := top ++ "/node_modules/child"
  let kid := make sub
  let .ok first := Tree.build opts [make "", make top, kid] |
    throw (IO.userError "first directory index")
  let entry := (opts.root, kid.path)
  unless first.directories.size == 2 && (first.directories.get? entry).isSome &&
      (first.node? sub).bind (·.parent) == some top do
    throw (IO.userError "nested slot was not recorded")
  let link := Node.create opts.root top (.obj []) (some "packages/parent")
  for rows in [[make "",kid], [make "",link,make "packages/parent",kid]] do
    let .ok current := Tree.build opts rows .null (some first) |
      throw (IO.userError "reparenting")
    let some child := current.node? sub | throw (IO.userError "child lost")
    unless child.search == [sub,""] && child.parent.isNone && child.fsParent == some "" &&
        current.directories.size == rows.length - 1 do
      throw (IO.userError "stale or linked parent reused")
  let .ok restored := Tree.build {opts with global := true} [make "",make top,kid] .null
      (some first) | throw (IO.userError "global reparenting")
  unless (restored.node? top).any (·.globalTop) &&
      (restored.node? sub).any (fun n => !n.globalTop && n.parent == some top) do
    throw (IO.userError "global state lost on directory cache hit")
  let changed := {opts with root := "/elsewhere"}
  let (moved, fresh) := kid.placeCached changed first.nodes first.directories {}
  unless (fresh.get? entry).isNone && (fresh.get? (changed.root,kid.path)).isSome &&
      moved.search == (kid.place changed first.nodes).search && moved.search == [sub] do
    throw (IO.userError "relative path reused across roots")
  let invalid := {kid with pkg := .obj [("dependencies",.obj [("a",.bool false)])]}
  let .error bad := Tree.build opts [make "",make top,invalid] .null (some first) |
    throw (IO.userError "cached directory hid invalid manifest")
  unless bad.message == "must provide string spec" do throw (IO.userError "wrong declaration error")

/-- workspaces/arborist/test/{node,edge,build-ideal-tree}.js. A cache key
    must distinguish peer policy, dev scope, workspace order and manifest
    edits. An installed node can already have a different override. -/
private def checkDeclarationCache : IO Unit := do
  let opts : Graph.Options := {root := "/p", home := "/home"}
  let prod := [("a", Json.str "1"), ("b", Json.str "2")]
  let table := fun name => Json.obj [(name, .str "*")]
  let pkg := fun entries => Json.obj [("dependencies", .obj entries),
    ("devDependencies", table "dev"), ("peerDependencies", table "peer")]
  let root := Node.create opts.root "" (pkg prod)
  let .ok first := Tree.build opts [root] | throw (IO.userError "declaration index")
  let some prior := first.declarations[""]? | throw (IO.userError "missing declaration")
  let some old := first.node? "" | throw (IO.userError "missing original node")
  let overridden := {old with deps := [{name := "other", spec := "^3"}]}
  let invalid := {root with pkg := (pkg prod).set "acceptDependencies" (.obj [("a", .bool false)])}
  let badDev := {root with pkg := (pkg prod).set "devDependencies" (.obj [("dev", .null)])}
  let nested := {root with parent := some "node_modules/parent"}
  let current := {opts with workspaces := [("a", "first"), ("A", "later")]}
  let changed := [root, overridden, nested, {nested with globalTop := true}, {root with inStore := true},
    {root with pkg := pkg prod.reverse}, {root with pkg := pkg [("a",.str "2")]},
    {root with link := some "workspace"}, invalid, badDev]
  let stale := Node.Declaration.read invalid.pkg (invalid.scope opts) prior
  for s in [opts, current, {current with workspaces := current.workspaces.reverse},
      {opts with legacyPeerDeps := true}, {opts with workspaces := [("t", "archive.tgz")]}] do
    for n in changed do
      for previous in [none, some prior, some stale] do
        let (observed, saved) := n.declareCached s previous
        unless saved.isSome == !n.isLink do throw (IO.userError "link declaration")
        match observed, n.declare s with
        | .ok a, .ok b =>
          unless a.deps == b.deps && a.pkg == b.pkg && a.parent == b.parent do
            throw (IO.userError "cached dependencies or placement")
        | .error a, .error b =>
          unless a.code == b.code && a.message == b.message do throw (IO.userError "declaration failure")
        | _, _ => throw (IO.userError "declaration success changed")
  let .ok ordered := Tree.build current [overridden] .null (some first) |
    throw (IO.userError "workspace declarations")
  unless (ordered.edgesOut "").map (·.name) == ["a", "peer", "b", "dev"] &&
      (ordered.edgesOut "").head?.map (·.spec) == some "file:first" do
    throw (IO.userError "workspace selection used old declarations")
  let .error err := Tree.build opts [invalid] .null (some first) |
    throw (IO.userError "stale manifest hid invalid accept")
  unless err.message == "accept field must be a string if provided" do
    throw (IO.userError "wrong cached error")
  let .ok clean := Tree.build opts [] .null (some first) | throw (IO.userError "clear inventory")
  unless clean.declarations.isEmpty do throw (IO.userError "removed node retained")

/-- arborist/test/node.js and edge.js. Empty slots and slots for nodes
    missing from the current inventory must not shadow a valid ancestor. -/
private def checkSlotSearch : IO Unit := do
  let opts : Graph.Options := {root := "/project", home := "/home"}
  let paths := ["node_modules/a/node_modules/b", "node_modules/a", ""]
  let make := fun loc => Node.create opts.root loc (.obj [])
  let dep : Dependency := {name := "@Scope/X", spec := "*"}
  let choices : List (Option String) := [none, some "absent", some "a", some "b"]
  let nodes : Map Node := Std.HashMap.ofList [("a", make "a"), ("b", make "b")]
  for first in choices do
    for next in choices do
      for last in choices do
        let mut slots : Std.HashMap (String × String) String := {}
        for parent in paths, selected in [first, next, last] do
          if let some target := selected then slots := slots.insert (parent, "@scope/x") target
        for parents in [[], paths, paths.reverse, paths ++ paths] do
          let src := {make "src" with search := parents}
          let idx : Index := {opts, order := [], nodes := nodes.insert "src" src, slots}
          let direct := Location.first? (fun loc => idx.nodes[loc]?) (idx.candidates src dep)
          let found := idx.resolve src dep
          let tree := Tree.connect idx
          let child := Resolver.resolve? tree "src" dep.name
          unless found.map Prod.fst == direct.map Prod.fst &&
              found.map (·.2.location) == direct.map (·.2.location) &&
              child.map (·.location) == direct.map (·.2.location) &&
              (Resolver.resolve? tree "missing" dep.name).isNone do
            throw (IO.userError "nearest slot or parent mismatch")

/-- dep-valid.js, edge.js, build-ideal-tree.js: a previous round can
    contain a stale slot, failed validation, or a different declaration. -/
private def checkValidationCache : IO Unit := do
  let dep : Dependency := {name := "x", spec := "file:local.tgz"}
  let o : Origin := {ctx := ⟨"/p","/home"⟩}
  let c : Candidate := {name := "x", version := "1.0.0", resolved := "file:/p/local.tgz"}
  let (hit, saved) := dep.checkCached none o c
  unless hit.valid && saved.isSome do throw (IO.userError "local archive should be cached")
  for parent in [o, {o with ctx.base := "/other"}, {o with resolved := "file:/other/p.tgz"},
      {o with locked := .obj []}] do
    for target in [c, {c with name := "Y"}, {c with isLink := true},
        {c with resolved := "file:/p/other.tgz"}, {c with version := "2.1.0"}] do
      for edge in [dep, {dep with spec := "^1"}, {dep with spec := "bad tag"},
          {dep with spec := "bad tag", accept := some "^2"}] do
        let (result, next) := edge.checkCached saved parent target
        unless result == edge.validate parent target && next.isSome == (parent.locked == .null) do
          throw (IO.userError "validation cache mismatch")
  let git := "git+file:///p/repo#"
  let sha := String.ofList (List.replicate 40 '1')
  let other := String.ofList (List.replicate 40 '2')
  let request := {dep with spec := git ++ "main::path:sub"}
  let gitCandidate := {c with resolved := git ++ sha ++ "::path:sub"}
  let changed := {o with locked := .obj [("dependencies",.obj [("x",.str (git ++ "old::path:sub"))])]}
  let (fresh, remembered) := request.checkCached none o {gitCandidate with gitRef := .fetched "main"}
  unless fresh.valid && remembered.isSome &&
      !(request.checkCached remembered o {gitCandidate with gitRef := .fetched "old"}).1.valid &&
      !(request.validate changed gitCandidate).valid &&
      !(request.validate o {gitCandidate with gitRef := .installed}).valid &&
      (request.validate changed {gitCandidate with gitRef := .fetched "main"}).valid do
    throw (IO.userError "Git validation reused a stale request")
  for (ref, path, expect) in [("main::path:sub", "", false), ("path:sub", "", true),
      ("main", "::path:sub", false), ("main::path:sub", "::path:sub", true),
      ("main::path:sub", "::path:other", false), ("HEAD::path:/sub/", "::path:sub", true),
      ("semver:^1::path:sub", "::path:sub", true), ("semver:^1::path:sub", "", false),
      (sha ++ "::path:sub", "::path:sub", true), (other ++ "::path:sub", "::path:sub", false),
      (other, "", false), (sha, "", true)] do
    let edge := {dep with spec := git ++ ref}
    unless (edge.validate o {c with resolved := git ++ sha ++ path}).valid == expect do
      throw (IO.userError s!"Git source mismatch {ref} {path}")
  unless !(request.validate o {c with resolved := git ++ "main::path:sub"}).valid do
    throw (IO.userError "A branch cannot stand in for a locked Git subpackage")
  let opts : Graph.Options := {root := "/p", home := "/home"}
  let make := Node.create opts.root
  let a := make "node_modules/a" (.obj [("version",.str "1.0.0")])
  let b := make "node_modules/b" (.obj [("version",.str "2.0.0")])
  let fields := [("a",Json.str "^1"),("b",Json.str "bad tag")]
  let root := fun ds => make "" (.obj [("dependencies",.obj ds)])
  let .ok initial := Index.build opts [root fields,a,b] |
    throw (IO.userError "first validation index")
  let first := Tree.reconnect initial {}
  let some prior := first.checks[""]? | throw (IO.userError "missing source cache")
  unless prior.size == 2 && prior.all Option.isSome &&
      (first.edgesOut "").map (·.errors.length) == [0,1] do
    throw (IO.userError "expected both a success and an error")
  let [original, _] := first.edgesOut "" | throw (IO.userError "incomplete source edges")
  let changed : List Edge := [
    {original with name := "A", slotName := ⟨_,rfl⟩}, {original with spec := "^2"},
    {original with kind := .peer}, {original with accept := some "*"},
    {original with original := some "latest"}, {original with src := a.location},
    {original with dest := none}, {original with problem := some .invalid},
    {original with errors := [("tag", ⟨"EINVALIDTAGNAME", "invalid"⟩)]},
    {original with overridePath := some ["app","a"]}, {original with selector := some "^1"}]
  for item in changed do
    unless item != original && item.share (some original) == item &&
        original.share (some item) == original do
      throw (IO.userError "partial match reused an edge")
  let some src := first.node? "" | throw (IO.userError "missing source")
  for deps in [src.deps, src.deps.reverse, [], changed.map (·.toDependency)] do
    unless (src.withDeclarations deps).deps == deps do
      throw (IO.userError "partial match reused declarations")
  for ds in [fields,fields.reverse,[("b",.str "2")],fields ++ [("c",.str "*")],[]] do
    for rows in [[a,b], [b], [], [{a with pkg := b.pkg},b]] do
      let .ok idx := Index.build opts (root ds :: rows) |
        throw (IO.userError "changed validation index")
      let direct := Tree.connect idx
      let reused := Tree.reconnect idx first.checks
      for loc in ["", a.location, b.location, "node_modules/c"] do
        unless direct.edgesOut loc == reused.edgesOut loc && direct.edgesIn loc == reused.edgesIn loc do
          throw (IO.userError "cached binding altered edge membership or order")
      for edges in [first.outgoing, first.outgoing.insert "" changed,
          first.outgoing.insert "" (first.edgesOut "").reverse] do
        let shared := Tree.reconnect idx first.checks edges
        for loc in ["", a.location, b.location, "node_modules/c"] do
          unless direct.edgesOut loc == shared.edgesOut loc && direct.edgesIn loc == shared.edgesIn loc do
            throw (IO.userError "stale previous edges changed results")

/-- workspaces/arborist/test/node.js, edge.js. Check the lookup against
    the original scan even for overlapping declarations in a partial tree. -/
private def checkSlotNames : IO Unit := do
  let names := ["a", "B", "A", "b", "@TEAM/One", "@team/one", "", "É-𐐀", "x@2"]
  let idx : Index := {opts := {root := "/p",home := "/h"}, nodes := {}, slots := {}, order := [""]}
  let edges : List Edge := names.mapIdx fun i name =>
    {name, spec := toString i, src := "", dest := if i % 2 == 0 then none else some name, problem := none}
  for row in [edges, edges.reverse, edges.drop 2, [], edges ++ edges] do
    let tree : Tree := {idx with outgoing := ({} : Map (List Edge)).insert "" row, incoming := {}}
    for name in names ++ ["missing", "@team/ONE", "X@2"] do
      let expected := row.find? fun e => e.name.toLower == name.toLower
      unless Resolver.edge? tree "" name == expected && (Resolver.edge? tree "absent" name).isNone do
        throw (IO.userError s!"cached edge priority changed for {name}")
  for e in edges do
    for name in names do
      let edited := {e with name, slotName := ⟨_,rfl⟩}
      unless e.key == e.name.toLower && edited.key == name.toLower &&
          (edited.share (some e)).key == name.toLower do
        throw (IO.userError "renamed edge kept a stale key")

private def checkWorkspaceMap : IO Unit := do
  let assignments := [("a","/one"), ("z","/z"), ("Ａ","/two")]
  let options : Graph.Options := {root := "/p", home := "/home"}
  let root := Node.create "/p" "" (.obj [("dependencies",.obj [("a",.str "^1")])])
  let .ok t := Tree.build (options.withWorkspaceMap assignments) [root] |
    throw (IO.userError "assigned workspace edges")
  unless t.opts.workspaces == assignments && (t.edgesOut "").map (·.name) == ["z","Ａ"] &&
      (Resolver.edge? t "" "a").map (·.spec) == some "file:/two" do
    throw (IO.userError "workspace assignment order or lookup")
  let .error bad := Tree.build (options.withWorkspaceMap (("A","bad.tgz") :: assignments)) [root]
      .null (some t) | throw (IO.userError "ignored superseded workspace error")
  unless bad.message == "workspace edges must be a symlink" do
    throw (IO.userError "unexpected workspace path error")

/-- Arborist Node.root replacement removes already registered children,
    but a later filesystem child may use the same directory prefix. -/
private def checkReplaced : IO Unit := do
  let opts : Options := {root := "/p", home := "/h"}
  let node := fun (loc : String) => Node.create "/p" loc (.obj [])
  let a := "node_modules/@s/É"
  let b := "node_modules/@S/é"
  let leaf := a ++ "/node_modules/leaf"
  let unrelated := a ++ "x"
  let root := Node.create "/p" "" (.obj [("dependencies", .obj [("@s/é", .str "*")])])
  let .ok original := Tree.build opts [root,node a,node leaf,node unrelated] |
    throw (IO.userError "replace fixture")
  for previous in [none,some original] do
    let .ok tree := Tree.build opts [root,node a,node leaf,node unrelated,node b] .null previous |
      throw (IO.userError "replace installed child")
    unless tree.order == ["",unrelated,b] && (tree.node? a).isNone && (tree.node? leaf).isNone &&
        !tree.declarations.contains a && !tree.declarations.contains leaf &&
        !tree.directories.contains (opts.root,(node a).path) &&
        (tree.edgesOut "").map (·.dest) == [some b] && (tree.edgesIn a).isEmpty &&
        (tree.edgesIn b).map (·.src) == [""] do
      throw (IO.userError "stale detached inventory, edge or cache")
  let .ok later := Tree.build opts [root,node a,node b,node leaf] |
    throw (IO.userError "late filesystem child")
  unless later.order == ["",b,leaf] && (later.node? leaf).bind Node.resolveParent == some "" do
    throw (IO.userError "later filesystem child was discarded")
  let p := "node_modules/p"
  let .ok adopted := Tree.build opts [root,node (p ++ "/" ++ a),node (p ++ "/" ++ b),node p] |
    throw (IO.userError "adoption")
  unless adopted.order == ["",p ++ "/" ++ a,p ++ "/" ++ b,p] &&
      adopted.slots[(p,slotKey "@s/é")]? == some (p ++ "/" ++ b) do
    throw (IO.userError "parent adoption lost a top node")
  let malformed := {node a with pkg := .obj [("dependencies", .obj [("bad", .bool true)])]}
  let .error _ := Tree.build opts [root,malformed,node b] |
    throw (IO.userError "replacement hid an earlier package error")

def run : IO Unit := do
  checkReplaced
  checkWorkspaceMap
  checkSlotNames
  checkValidationCache
  checkSlotSearch
  checkDeclarationCache
  checkAssembly
  checkDirectoryCache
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
  unless nested == [⟨"b", "file:/p/b", .workspace, none, none, ⟨_,rfl⟩⟩, ⟨"a", "^1", .prod, none, none, ⟨_,rfl⟩⟩] do
    throw (IO.userError "workspace ownership")
  let .ok owned := Dependency.collect pkg {
      workspaces := [("A", "/p/one"), ("a", "/p/two")] } |
    throw (IO.userError "workspace aliases")
  unless owned == [⟨"A", "file:/p/one", .workspace, none, none, ⟨_,rfl⟩⟩,
      ⟨"z", "1", .peer, none, none, ⟨_,rfl⟩⟩, ⟨"x", "*", .peerOptional, none, none, ⟨_,rfl⟩⟩,
      ⟨"b", "1", .prod, none, none, ⟨_,rfl⟩⟩] do
    throw (IO.userError "first workspace and order of the other groups")
  let .error e := Dependency.collect (pkg.set "dependencies" (.obj [("a", .bool true)]))
      {workspaces := [("a", "/p/one")]} | throw (IO.userError "ignored invalid declaration")
  unless e == "must provide string spec" do throw (IO.userError "workspace spec error")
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
  let direct := Json.obj [("version", .str "1.0.0"), ("resolved", .str "https://example.invalid/a.tgz")]
  let identity := node.pkg.set "name" (.str node.name)
  let known := {node with pkg := identity}
  let aliasPkg := identity.set "name" (.str "other")
  let alias := direct.set "name" (.str "other")
  let byDigest := (alias.erase "resolved").set "integrity" (.str "digest")
  unless Actual.matchesArchive node.name direct identity &&
      Actual.matchesArchive node.name byDigest aliasPkg &&
      !(Actual.matchesArchive node.name direct aliasPkg) &&
      !(Actual.matchesArchive node.name byDigest (aliasPkg.set "version" (.str "2.0.0"))) &&
      (Actual.decorateObserved opts.root alias known true).resolved.isEmpty &&
      (Actual.decorateObserved opts.root byDigest known true).integrity.isEmpty &&
      (Actual.decorateObserved opts.root alias known false).resolved == direct.text "resolved" &&
      !(Actual.checkArchive (direct.set "link" (.bool true))) && !(Actual.checkArchive info) do
    throw (IO.userError "load-actual.js: reused stale registry archive after a lock-only update")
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
