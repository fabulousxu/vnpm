import Vnpm.Api.Funding
import Vnpm.Graph.Funding

namespace Vnpm.Api.Funding.Tree

open Graph.Funding

/-- The opaque JS references are indexed by their position. Missing
    packages are reachable only as a possible root, never as children. -/
structure Row where
  name : String
  version : String
  showVersion : Bool
  funding : Input
  present : Bool
  children : List String
  workspaceEdges : List String
  extras : List String

def names : Json → Except Error (List String)
  | .arr xs => xs.mapM fun value =>
    match value with
    | .str key => pure key
    | _ => throw invalid
  | _ => .error invalid

def row : Json → Except Error Row
  | .arr [.str name,.str version,.bool showVersion,data,.bool present,children,ws,extras] => do
    return ⟨name,version,showVersion,← input data,present,← names children,← names ws,← names extras⟩
  | _ => .error invalid

structure Source where
  countOnly : Bool
  packageName : Bool
  nodeName : Bool
  selected : List String
  nodes : Graph.Map Row

def read : Json → Except Error Source
  | .arr [.bool count,.bool pkg,.bool name,ws,.arr rows] => do
    let selected ← names ws
    let values ← rows.mapM row
    let nodes := Std.HashMap.ofList (values.mapIdx (fun i r => (toString i,r)))
    let good := fun (id : String) => nodes.contains id
    if values.isEmpty || !selected.all good ||
        !(values.all fun r => r.children.all good && r.workspaceEdges.all good && r.extras.all good) then throw invalid
    return ⟨count,pkg,name,selected,nodes⟩
  | _ => .error invalid

def scope (s : Source) : Except Error Graph.Locations := do
  let children := fun id => (s.nodes[id]?.map Row.workspaceEdges).getD []
  let initial := s.selected.foldl Graph.Walk.Queue.push {}
  let .ok seen := Graph.Walk.reachableFrom children initial s.nodes.size | throw invalid
  return seen.fold (init := seen) fun result id =>
    ((s.nodes[id]?.map Row.extras).getD []).foldl (·.insert ·) result

def Row.info (r : Row) : Json :=
  .arr [.bool r.showVersion, normalize r.funding]

def child (s : Source) (allowed : Graph.Locations) (id : String) : Option Child := do
  guard (allowed.isEmpty || allowed.contains id)
  let r ← s.nodes[id]?
  guard r.present
  return ⟨id,r.name,r.version,valid r.funding,r.info⟩

/-- Object.assign copies the enumerable trailingDependencies symbol.
    A nested promotion can replace the outer symbol. Store references
    to already rendered entries, so sharing never expands into copies. -/
structure Group extends Level where
  nested : Option Json := none

def Group.symbol (g : Group) : Option Json :=
  if g.trailing.fields.isEmpty then none else some (g.nested.getD g.trailing)

def Group.json (g : Group) := Json.arr [g.entries, g.symbol.getD .null]

def promote (g sub : Group) : Group :=
  {g.toLevel.promote sub.toLevel with nested := sub.symbol <|> g.nested}

def record (g : Group) (n : Child) (sub : Group) (table : Array Json) : Group × Array Json :=
  if n.funded then
    ({g with direct := g.direct.set n.name (.str n.id)},table.push (.arr [.str n.id,n.info,sub.json]))
  else (promote g sub,table)

def view (s : Source) (allowed : Graph.Locations) : View Group (Array Json) where
  empty := {}
  children := fun id => ((s.nodes[id]?.map Row.children).getD []).filterMap (child s allowed)
  merge := if s.countOnly then fun group _ _ entries => (group,entries) else record

def nameSource (s : Source) :=
  if s.packageName then "package" else if s.nodeName then "name" else "path"

def result (s : Source) (root : Row) (g : Group) (p : Progress) (table : Array Json) : Json :=
  if s.countOnly then .arr [.num p.count]
  else .arr [.num p.count,.str (nameSource s),root.info,g.json,.arr table.toList]

def run (data : Json) : Result := do
  let s ← read data
  let some root := s.nodes["0"]? | throw invalid
  let allowed ← scope s
  let .ok (group,state,table) := walk (view s allowed) "0" {} #[] (s.nodes.size+1) | throw invalid
  return result s root group state table

end Vnpm.Api.Funding.Tree
