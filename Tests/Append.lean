import Vnpm.Resolver.Mutation

namespace Tests.Append

open Vnpm Vnpm.Graph Vnpm.Resolver

deriving instance BEq for Vnpm.Graph.Node

private def opts : Graph.Options := {root := "/project", home := "/home"}

private def checked {α : Type} (x : Except Graph.Error α) : IO α := do
  match x with
  | .ok v => return v
  | .error e => throw (IO.userError s!"{e.code} {e.message}")

private def pkg (name : String) (fields : Json.Fields := []) (version := "1.0.0") : Json :=
  .obj ([("name", .str name), ("version", .str version)] ++ fields)

private def deps (names : List String) : String × Json :=
  ("dependencies", .obj (names.map fun name => (name, .str "^1.0.0")))

private def fixture (name : String) (fields : Json.Fields := []) (version := "1.0.0") :=
  Node.create opts.root (Location.dependency "" name) (pkg name fields version)

private def load (records : List Node) (options := opts) (lock : Json := .null) : IO Tree := do
  let t ← checked (Tree.build options records lock)
  checked (Mutation.reconnect t t.all)

private def compare (label : String) (fast full : Tree) : IO Unit := do
  unless fast.order == full.order && fast.nodes.size == full.nodes.size &&
      fast.slots.size == full.slots.size && fast.flags.size == full.flags.size &&
      fast.directories.size == full.directories.size && fast.declarations.size == full.declarations.size &&
      fast.outgoing.size == full.outgoing.size && fast.incoming.size == full.incoming.size do
    throw (IO.userError s!"{label} changed index membership")
  for (key, loc) in full.slots do
    unless fast.slots[key]? == some loc do throw (IO.userError s!"{label} lost slot {loc}")
  for loc in full.order do
    unless fast.node? loc == full.node? loc && fast.outgoing[loc]? == full.outgoing[loc]? &&
        fast.incoming[loc]? == full.incoming[loc]? && fast.flagsAt loc == full.flagsAt loc do
      throw (IO.userError s!"{label} changed {loc} or its ordered edges")

private def compareOwners (t : Tree) : IO Unit := do
  let some s := t.appendState | throw (IO.userError "missing owner map")
  let names := (t.all.flatMap fun n => n.deps.map Dependency.key).eraseDups
  unless s.owners.size == names.length do throw (IO.userError "extra or missing owner keys")
  for key in "unrequested" :: names do
    let expected := t.order.filter fun loc => (t.edgesOut loc).any (·.key == key)
    unless (s.owners[key]?.getD []).reverse == expected do
      throw (IO.userError s!"changed owner order for {key}")

private def compareBack (t : Tree) : IO Unit := do
  let some s := t.appendState | throw (IO.userError "missing placement state")
  let some back := s.back | throw (IO.userError "unexpected full reversal")
  let names := (t.all.map fun n => n.name.toLower).eraseDups
  unless back.providers.size == names.length && back.entries.size == t.incoming.size do
    throw (IO.userError "wrong provider or incoming index size")
  for key in names do
    let expected := t.all.filterMap fun n => if n.name.toLower == key then some n.location else none
    unless (back.providers[key]?.getD []).mergeSort == expected.mergeSort do
      throw (IO.userError s!"wrong providers for {key}")
  for loc in t.order do
    unless back.entries[loc]? == t.incoming[loc]? do
      throw (IO.userError s!"lost inverse for {loc}")

private def testReverse : IO Unit := do
  let root := Node.create opts.root "" (pkg "root" [deps ["a","b","absent"]])
  let a := fixture "a" [deps ["x","X"]]
  let x := Node.create opts.root "node_modules/x" (pkg "alias-target")
  let parsed ← load [root,a,x]
  compareBack parsed
  let some src := parsed.node? a.location | throw (IO.userError "missing requester")
  let [dep] := src.deps | throw (IO.userError "case folding lost the single declaration")
  unless dep.name == "X" && (parsed.edgesIn x.location).map (·.name) == ["X"] do
    throw (IO.userError "unexpected declaration priority")
  -- The manifest path coalesces equal keys. Supply a graph with both
  -- declarations explicitly to exercise multiplicity in the inverse.
  let repeated := {src with deps := [{dep with name := "x", slotName := ⟨_,rfl⟩},dep]}
  let before := Graph.Append.prepare
    {parsed.toIndex with nodes := parsed.nodes.insert a.location repeated} {} {}
  compareBack before
  let twice := {before.toIndex with order := [a.location, "", a.location, "outside"]}
  let rev := Tree.reverseEdges twice before.outgoing
  let original := before.edgesIn x.location
  unless (original.map (·.name)) == ["x","X"] && original.length == 2 && rev[x.location]? == some (original ++ original) &&
      rev[a.location]? == before.incoming[a.location]? &&
      rev["absent"]?.isNone && rev["outside"]?.isNone && rev.size == 2 do
    throw (IO.userError "lost duplicate sources or created empty reverse rows")
  let after ← checked (Mutation.insert before a.location (fixture "x" [deps ["a"]]) false [])
  let nested := Location.dependency a.location "x"
  unless after.tree.incoming[x.location]?.isNone &&
      ((after.tree.edgesIn nested).map (·.name)) == (original.map (·.name)) &&
      ((after.tree.edgesIn a.location).map (·.src)) == ["", nested] do
    throw (IO.userError "shadowing lost order or failed to remove the last edge")
  compareBack after.tree
  let wrong := {before.toIndex with slots := before.slots.insert ("", "absent") a.location}
  let malformed := Graph.Append.prepare wrong {} {}
  let some state := malformed.appendState | throw (IO.userError "missing fallback state")
  unless state.back.isNone do throw (IO.userError "captured a slot with the wrong name")
  let some (updated, _) := Graph.Append.tryInsert? malformed "" (fixture "b") false |
    throw (IO.userError "failed to use full reversal")
  compare "full reverse fallback" updated (Tree.connect updated.toIndex)
  unless (updated.edgesIn a.location).length == 2 do
    throw (IO.userError "full reversal dropped a second slot")

private def testOwners : IO Unit := do
  let before := ({} : Map (List String)).insert "x" ["a","b"]
  let after := Graph.Append.register before "c" ["x","y","x","y"]
  unless after["y"]? == some ["c"] && after["x"]? == some ["c","a","b"] do
    throw (IO.userError "a repeated key added its requester twice")
  let first := fixture "first" [deps ["a","x"]]
  let root := Node.create opts.root "" (pkg "root" [deps ["a","A","b"]])
  let full ← load [root,first]
  compareOwners full
  let wrong := {full.toIndex with order := ["","absent"]}
  unless !(Graph.Append.listed wrong) &&
      (Graph.Append.prepare wrong full.checks full.outgoing).appendState.isNone do
    throw (IO.userError "owner map used an inventory with stale keys")
  let some src := full.node? "" | throw (IO.userError "missing root")
  let index := {full.toIndex with nodes := full.nodes.insert "" {src with deps := src.deps ++ src.deps}}
  let repeated := Graph.Append.prepare index {} {}
  compareOwners repeated
  let next ← checked (Mutation.insert repeated "" (fixture "b") false [])
  compareOwners next.tree
  let rebuilt ← checked (Mutation.reconnect repeated (repeated.all ++ [fixture "b"]) ["node_modules/b"])
  compare "repeated" next.tree rebuilt

/-- Compare the actual insert call, the direct incremental path and a new
    index. Use different prior states so that discrepancies can accumulate. -/
private def sequence (root : Node) (steps : List (String × Node)) : IO Unit := do
  let mut fast ← load [root]
  let mut full ← load [root]
  for (target, dep) in steps do
    let fresh := Mutation.clone fast target dep
    let some (direct, node) := Graph.Append.tryInsert? fast target fresh false |
      throw (IO.userError s!"expected incremental placement at {fresh.location}")
    let next ← checked (Mutation.insert fast target dep false [])
    let slot := Mutation.clone full target dep
    full ← checked (Mutation.reconnect full (full.all ++ [slot]) [slot.location])
    fast := next.tree
    unless next.installed == node && direct.appendState.isSome && fast.appendState.isSome do
      throw (IO.userError "lost append state")
    compare fresh.location direct full
    compare fresh.location fast full
    compareOwners fast
    compareOwners full
    compareBack direct
    compareBack fast
    compareBack full

-- workspaces/arborist/test/case-insensitive-map.js, "preserves case folding
-- and Unicode normalization". A new equivalent slot must refresh the same
-- edges in the incremental and fully rebuilt trees.
private def testNormalizedPlacement : IO Unit := do
  for (name,actual,key) in [
      ("K","K","k"), ("É","e\u0301","e\u0301"), ("ΤΣ","τς","τς"),
      ("𐐀","𐐨","𐐨"), ("ﬀ","FF","ff"), ("@Ｆoo/Ｃ","@foo/c","@foo/c")] do
    let root := Node.create opts.root "" (pkg "root" [deps [name]])
    let base ← load [root]
    let fresh := Mutation.clone base "" (fixture actual)
    let some (fast,_) := Graph.Append.tryInsert? base "" fresh false |
      throw (IO.userError s!"no fresh normalized slot for {name}")
    let full ← checked (Mutation.reconnect base [root,fresh] [fresh.location])
    compare name fast full
    let some ready := fast.appendState | throw (IO.userError "no append indices")
    let some back := ready.back | throw (IO.userError "no inverse indices")
    let alias := Mutation.clone fast "" (fixture name)
    unless ready.owners[key]? == some [""] && back.providers[key]? == some [fresh.location] &&
        fast.slots[("",key)]? == some fresh.location &&
        (edge? fast "" actual).map (·.name) == some name &&
        (edge? fast "" name).bind (·.dest) == some fresh.location &&
        (fast.edgesIn fresh.location).map (·.name) == [name] &&
        (Graph.Append.tryInsert? fast "" alias false).isNone do
      throw (IO.userError s!"incorrect normalized indices or repeated insertion for {name}")

def run : IO Unit := do
  testNormalizedPlacement
  testOwners
  testReverse
  -- arborist/test/place-dep.js, edge.js, node.js and build-ideal-tree.js.
  let root := Node.create opts.root "" (pkg "root" [deps ["a","b","x","@scope/p","missing"]])
  let a := fixture "a" [deps ["x","b","@scope/p"], ("peerDependencies", .obj [("peer", .str "^2")])]
  let b := fixture "b" [deps ["a","x"], ("optionalDependencies", .obj [("opt", .str "*")])]
  let x := fixture "x" [deps ["@scope/p"]] "2.0.0"
  let scopeNode := fixture "@scope/p" [deps ["x","a"]]
  let base := [a,b,x,scopeNode,fixture "peer",fixture "opt"]
  for offset in [:base.length] do
    let rotated := base.drop offset ++ base.take offset
    for order in [rotated, rotated.reverse] do
      let steps := order.map fun n => ("", n)
      sequence root (steps ++ [
        (a.location, fixture "x" [deps ["b","a"]]), (b.location, fixture "x" [deps ["A"]]),
        (a.location, fixture "peer" [] "2.0.0"), (a.location, scopeNode),
        (Location.dependency a.location "x", fixture "b" [deps ["x","a"]]),
        (scopeNode.location, fixture "x" [deps ["a"]])])
  let rootOnly ← load [root]
  let regular ← load [root,a]
  let below := Node.create opts.root (Location.dependency a.location "orphan") (pkg "orphan")
  let orphan ← load [root,below]
  let link := Node.create opts.root a.location a.pkg (some "packages/a")
  let linked ← load [root,link,Node.create opts.root "packages/a" a.pkg]
  let global ← load [root] {opts with global := true}
  let locked ← load [root] opts (.obj [("", root.pkg)])
  let workspace ← load [root] {opts with workspaces := [("a", "packages/a")]}
  let overridePkg := Json.set root.pkg "overrides" (.obj [("z", .str "^2")])
  let changed ← load [{root with pkg := overridePkg}]
  for (tree, fresh, legacy) in [(regular,a,false), (rootOnly,a,true), (rootOnly,link,false),
      (orphan,a,false), (linked,b,false), (global,a,false), (workspace,a,false), (locked,a,false),
      (changed,a,false)] do
    unless (Graph.Append.tryInsert? tree "" fresh legacy).isNone do
      throw (IO.userError "used incremental path on ineligible insertion")
  let repaired ← checked (Mutation.insert orphan "" a false [])
  unless (repaired.tree.node? below.location).bind (·.parent) == some a.location do
    throw (IO.userError "failed to reparent after enclosing insertion")
  let invalid := fixture "bad" [("dependencies", .obj [("x", .null)])]
  let .error err := Mutation.insert regular "" invalid false [] |
    throw (IO.userError "invalid declaration lost")
  unless err.message == "must provide string spec" do throw (IO.userError "wrong insert error")
  IO.println "Incremental insertion: 144 steps match complete rebuilds, 9 fallbacks and errors verified."

end Tests.Append
