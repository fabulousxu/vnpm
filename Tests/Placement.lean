import Lean.Data.Json
import Tests.TreeProbe
import Vnpm.Resolver.CanPlace

namespace Tests.Placement

open Vnpm Vnpm.Graph Vnpm.Resolver

def nodeRows (t : Tree) : Except Graph.Error (List Lean.Json) := do
  let mut rows := []
  for n in t.all do
    let loc := n.location
    let deep := ["a", "b", "p", "x", "@s/c"].map (deepest? t loc ·)
    let groups ← [0,1,2].mapM fun (k : Nat) => do
      let set ← gather t [loc] fun e => match k with
        | 0 => true
        | 1 => e.problem.isNone
        | _ => e.problem.isNone && e.dest != some loc
      return set.toList.mergeSort (· ≤ ·)
    let peers := (← peerEntries t loc).map fun entry =>
      (entry.edge.src ++ "|" ++ entry.edge.name, Lean.toJson (entry.members.toList.mergeSort (· ≤ ·)))
    let dedupe ← [(false,false),(true,false),(false,true),(true,true)].mapM fun (p,e) =>
      canDedupe t n p e false
    let others ← t.all.mapM fun m => do
      return Lean.Json.arr #[.str m.location, .bool (matchesIn t n m), .bool (← canReplace t m n)]
    rows := Lean.Json.arr #[.str loc, Lean.toJson deep, Lean.toJson groups, Lean.Json.mkObj peers,
      Lean.toJson dedupe, Lean.toJson others] :: rows
  return rows.reverse

def relations (input : String) : Lean.Json := Id.run do
  let .ok d := Json.parse input | return .null
  match (TreeProbe.assemble d).bind nodeRows with
  | .error e => return TreeProbe.error e
  | .ok rows => return Lean.toJson rows

def context (d : Json) (root := "/p") : Except Graph.Error (Context × Node) := do
  let tree ← TreeProbe.assemble (d.get "tree") root
  let proposed ← TreeProbe.assemble (d.get "proposed") root
  let failed := (d.get "failed").items
  let nodes := proposed.nodes.map fun loc n =>
    if failed.contains (.str loc) then {n with error := some ⟨"", "broken dependency"⟩} else n
  let proposed := {proposed with nodes, appendState := none}
  let some dep := proposed.node? (d.text "dep") | throw ⟨"", "missing dep"⟩
  let some entry := edge? tree (d.text "nodeLoc") dep.name | throw ⟨"", "missing request"⟩
  let policy : Policy := {
    preferDedupe := GraphProbe.flag d "preferDedupe"
    explicitRequest := GraphProbe.flag d "explicitRequest"
    vulnerable := fun n => (d.get "vulnerable").items.contains (.str (n.name ++ "@" ++ n.version)) }
  return (⟨tree, proposed, entry, policy, none⟩, dep)

def describe (d : Decision) : Lean.Json :=
  Lean.toJson [d.dep.name, d.dep.version, d.edge.src, d.edge.kind.label, d.edge.name, d.edge.spec,
    d.target, d.result.label, d.self.label]

def check (input : String) : Lean.Json := Id.run do
  let .ok d := Json.parse input | return .null
  let .ok (ctx, dep) := context d | return .null
  match ctx.check (d.text "targetLoc") dep with
  | .error e => return TreeProbe.error e
  | .ok r =>
    let children := r.children.mergeSort (fun a b => a.level ≤ b.level)
    return Lean.Json.arr #[describe r.decision, Lean.toJson (children.map describe),
      Lean.toJson (r.conflicts.map describe)]

end Tests.Placement

namespace Tests.Placement

open Vnpm Vnpm.Resolver Vnpm.Graph

def run : IO Unit := do
  let pkg := fun name v => Json.obj [("name", .str name), ("version", .str v)]
  let root := (pkg "app" "1.0.0").set "dependencies" (.obj [("x", .str "1"), ("b", .str "1")])
  let parent := (pkg "x" "1.0.0").set "dependencies" (.obj [("a", .str "1")])
  let peer := (pkg "a" "1.0.0").set "peerDependencies" (.obj [("b", .str "2")])
  let node := Node.create "/p"
  let x := "node_modules/x"
  let opts : Graph.Options := {root := "/p", home := "/home"}
  let .ok tree := Tree.build opts [node "" root, node x parent, node "node_modules/b" (pkg "b" "1.0.0")] |
    throw (IO.userError "current tree")
  let .ok proposed := Tree.build opts [node "" parent, node "node_modules/a" peer,
      node "node_modules/b" (pkg "b" "2.0.0")] | throw (IO.userError "proposed tree")
  let some edge := edge? tree x "a" | throw (IO.userError "missing placement edge")
  let some dep := proposed.node? "node_modules/a" | throw (IO.userError "missing placement proposal")
  let ctx : Context := {tree, proposed, entry := edge}
  let .ok top := ctx.check "" dep | throw (IO.userError "top placement")
  let .ok nested := ctx.check x dep | throw (IO.userError "nested placement")
  unless top.decision.self == .ok && top.decision.result == .conflict &&
      top.conflicts.map (·.dep.name) == ["b"] && nested.decision.result == .ok &&
      !(ctx.check "missing" dep).isOk && (deepest? proposed dep.location "b") == some "" do
    throw (IO.userError "peer placement, self vs group or missing target")
  IO.println "Peer placement, conflict witnesses and nesting checks passed."

end Tests.Placement
