import Vnpm.Graph.Explain
import Vnpm.Data.Utf16

namespace Vnpm.Graph.PeerReport

/-- Capture only the information printed at a conflict. The old dependency
    and its incoming edges can disappear during the very next replacement. -/
structure Report where
  owner : Json
  edge : Json
  current : Option Json
  peer : Option Json := none
  currentEdge : Option Json := none
  /-- Nested placement reports the old node directly in peerConflict,
      whereas a top-level conflict has a { current, peer } pair. -/
  nestedCurrent : Option Json := none
  deriving Repr

def width (t : Tree) : Nat :=
  t.incoming.toList.foldl (fun n kv => max n kv.2.length) 0

/-- For a full report each distinct node can contribute at most one
    expansion along a branch. Allow all incoming edges at every level. -/
def fullDepth (trees : List Tree) : Nat :=
  let bound := trees.foldl (fun count tree => count + tree.nodes.size + 2 * width tree) 0
  bound + 1

structure Evidence where
  terminal : Report
  file : Report
  depth : Nat
  deriving Repr

def evidence (trees : List Tree) (describe : Nat → Report) : Evidence :=
  let depth := fullDepth trees
  ⟨describe 4, describe depth, depth⟩

def originName (t : Tree) (e : Edge) : String :=
  match t.node? e.src with
  | none => "the root project"
  | some n => if n.isRoot then "the root project" else n.name

/-- npm counts UTF-16 units and always permits the final name. -/
def abbreviateFrom (size : Nat) : List String → List String
  | [] => []
  | name :: rest =>
    let next := size + Utf16.length name
    if next ≥ 50 && !rest.isEmpty then ["..."] else name :: abbreviateFrom next rest

def abbreviated (names : List String) : List String := abbreviateFrom 0 names

/-- When a new target is attached, Node._reloadNamedEdges visits existing
    consumers in preorder, ordinary children before filesystem children.
    Consumers created after the target register on their own arrival. -/
def registration (t : Tree) (positions : Map Nat) (target : Nat) (e : Edge) : List Nat := Id.run do
  let index := fun loc => positions[loc]?.getD positions.size
  let source := index e.src
  if source ≥ target then return [1, source]
  let some n := t.node? e.src | return [1, source]
  return 0 :: n.search.reverse.map fun loc =>
    let offset := if (t.node? loc).any (·.fsParent.isSome) then positions.size else 0
    offset + index loc

def registeredAt (positions : Map Nat) (t : Tree) (location : String) (edges : List Edge) : List Edge :=
  let rank := registration t positions (positions[location]?.getD positions.size)
  edges.mergeSort fun a b => rank a ≤ rank b

def registered (t : Tree) (location : String) (edges : List Edge) : List Edge :=
  registeredAt (Std.HashMap.ofList t.order.zipIdx) t location edges

/-- PlaceDep first explains the request, then the current package in the
    same inventory. Share completed explanations, including cycle cuts,
    before applying the independent terminal and file display limits. -/
def project (t : Tree) (e : Edge) (current : Option Node) (via : Option Edge) :
    Except Error (Json × Option Json) := do
  let positions := Std.HashMap.ofList t.order.zipIdx
  let incoming := fun tree loc => registeredAt positions tree loc ((tree.edgesIn loc).filter Explain.retained)
  let ctx := {Explain.context t [] with incoming}
  let fuel := t.nodes.size + 1
  let (origin, memo) ← if t.nodes.contains e.src then Explain.produce ctx e.src {} {} true fuel
    else pure (.obj [], {})
  let request := Explain.edgeValue t e origin
  let some n := current | return (request, none)
  let ctx := match via with
    | none => ctx
    | some witness => {ctx with incoming := fun tree loc =>
        if loc == n.location then [witness] else incoming tree loc}
  let (found, _) ← Explain.produce ctx n.location {} memo true fuel
  return (request, some found)

def reasons (t : Tree) (location : String) (via : Option Edge) : List Edge :=
  match via with
  | some e => [e]
  | none => registered t location ((t.edgesIn location).filter Explain.retained)

def limit (depth : Nat) := (depth + 1) / 2

def summaryNames (names : List String) : String :=
  if names.isEmpty then ""
  else toString names.length ++ " more (" ++
    String.intercalate ", " (abbreviated names) ++ ")"

def summary (t : Tree) (edges : List Edge) : String :=
  summaryNames (edges.map (originName t))

def heading (n : Node) : Json :=
  if n.isRoot then .obj [("location", .str n.path)]
  else ((Explain.identity n).set "location" (.str n.location)).set "isWorkspace" (.bool n.workspace)

abbrev Sources := List (Tree × Node)

/-- Keep the original order of the live edges, including invalid requests
    from the project. A virtual tree has its own insertion order. -/
def node (t : Tree) (n : Node) (via : Option Edge) (seen : Locations) (depth : Nat)
    (sources : Sources := []) : Json :=
  if n.isRoot then
    -- A virtual sourceReference stands in for a node in the enclosing
    -- tree. Resolving the reference does not consume a display level.
    match sources with
    | [] => heading n
    | (outer, src) :: rest => node outer src via {} depth rest
  else
    match depth with
    | 0 => heading n
    | remaining + 1 => Id.run do
      if seen.contains n.location then return Explain.identity n
      let next := seen.insert n.location
      let edges := reasons t n.location via
      let count := limit (remaining + 1)
      let rows := (edges.take count).map fun e =>
        let fromNode := (t.node? e.src).map (fun src => node t src none next remaining sources)
        Explain.edgeValue t e (fromNode.getD (.obj []))
      let links := t.all.filterMap fun link =>
        if link.link == some n.location then some (node t link none next remaining sources) else none
      return (((heading n).set "dependents" (.arr rows)).set "linksIn" (.arr links)).set
        "more" (.str (summary t (edges.drop count)))
termination_by (depth, sources.length)

def edge (t : Tree) (e : Edge) (depth : Nat) (sources : Sources := []) : Json :=
  let src := (t.node? e.src).map fun n => node t n none {} (depth - 1) sources
  Explain.edgeValue t e (src.getD (.obj []))

def owner (proposed : Tree) : Json :=
  let source := ((proposed.node? "").map Node.pkg).getD (.obj [])
  ((Json.obj []).assign "name" (source.get? "name")).assign "version" (source.get? "version")

end Vnpm.Graph.PeerReport
