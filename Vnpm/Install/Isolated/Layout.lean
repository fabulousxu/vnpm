import Vnpm.Install.Isolated.Key

namespace Vnpm.Install.Isolated

open Graph Config

inductive Kind where
  | member | undeclared | store | bundled | link
  deriving Repr, BEq

def Kind.label : Kind → String
  | .member => "member"
  | .undeclared => "undeclared"
  | .store => "store"
  | .bundled => "bundled"
  | .link => "link"

/-- origin indexes the logical tree, whereas path and target are locations
    on disk. Only undeclared workspace placeholders stay off disk. -/
structure Item where
  kind : Kind
  origin : String
  path : String
  name : String
  target : Option String := none
  resolved : String := ""
  optional : Bool := false
  owner : String := ""
  deriving Repr

-- A declared member may have no second link (e.g. an optional directory).
def Item.physical (e : Item) := e.kind != .undeclared

structure Layout where
  view : View
  keys : Graph.Map String
  rows : Graph.Map Item := {}
  order : Array String := #[]
  seen : Locations := {}

def Layout.all (l : Layout) := l.order.toList.filterMap (l.rows[·]?)

def Layout.add (l : Layout) (key : String) (item : Item) : Layout :=
  let id := key.toLower
  let order := if l.rows.contains id then l.order else l.order.push id
  {l with rows := l.rows.insert id item, order}

def memberParent (declared : Bool) (loc : String) := if declared then "" else loc

def Layout.member (l : Layout) (loc : String) : Except Graph.Error Layout := do
  let some n := l.view.tree.node? loc | throw ⟨"EINVALIDTREE","Missing workspace: " ++ loc⟩
  let name := package n
  let declared := l.view.direct.contains name
  let kind := if declared then Kind.member else .undeclared
  let path := Location.dependency (memberParent declared loc) name
  return l.add name {kind,origin := loc,path,name,target := some loc}

def Layout.store (l : Layout) (loc : String) : Except Graph.Error Layout := do
  let some n := l.view.tree.node? loc | throw ⟨"EINVALIDTREE","Missing store origin: " ++ loc⟩
  let some key := l.keys[loc]? | throw ⟨"EINVALIDTREE","Missing store key: " ++ loc⟩
  let some path := location key (package n) | throw ⟨"EINSTALL","Invalid store entry: " ++ key⟩
  if (l.rows[path.toLower]?).isSome then return l
  return l.add path {kind := .store,origin := loc,path,name := package n,resolved := n.resolved
                     optional := (l.view.tree.flagsAt loc).optional}

/-- Bundle closures are ordinary slots outside the store. Expand each
    reachable node at most once, descending last edge first. -/
def Layout.bundles (l : Layout) : Except Graph.Error Layout := do
  let t := l.view.tree
  let roots := "" :: (t.all.filter (·.fsParent == some "")).map (·.location)
  let mut stack := (roots.flatMap fun loc => ((t.edgesOut loc).filter (Bundle.explicit t)).filterMap (·.dest)).reverse
  if stack.isEmpty then return l
  let mut seen : Locations := {}
  let mut layout := l
  let budget := stack.length + t.order.foldl (fun k loc => k + (t.edgesOut loc).length) 0
  for _ in [:budget] do
    let loc :: rest := stack | break
    stack := rest
    if seen.contains loc then continue
    seen := seen.insert loc
    let some n := t.node? loc | throw ⟨"EINVALIDTREE","Missing bundle entry: " ++ loc⟩
    layout := layout.add loc {
      kind := .bundled,origin := loc,path := loc,name := n.name
      resolved := n.resolved,optional := (t.flagsAt loc).optional}
    stack := ((t.edgesOut loc).filterMap (·.dest)).reverse ++ stack
  if !stack.isEmpty then throw ⟨"EINVALIDTREE","Bundle discovery exceeded graph size"⟩
  return layout

def storeRef (dest : String) := "file:" ++ (dest.drop "node_modules/".length).toString

def Layout.connect (l : Layout) (parent owner loc : String) (external optional : Bool) :
    Except Graph.Error Layout := do
  let some n := l.view.tree.node? loc | return l
  let some key := l.keys[loc]? | return l
  let some dest := (if external then location key (package n) else some loc) | return l
  if external && !l.rows.contains dest.toLower then return l
  if !external && !l.view.isMember loc then return l
  let name := if external || n.packageName.isEmpty then n.name else n.packageName
  if !slotName name then throw ⟨"EINSTALL","Unsafe linked dependency: " ++ name⟩
  let path := Location.dependency parent name
  let resolved := if external then storeRef dest else n.resolved
  return l.add path {kind := .link,origin := loc,path,name := key,target := some dest,resolved,optional,owner}

/-- Expand the owner before siblings and append each link on return.
    A cycle closes by adding an edge to the already visited package. -/
def process (l : Layout) (loc : String) (external : Bool) (fuel : Nat) :
    Except Graph.Error Layout := do
  -- A member reached via an optional edge has no external store slot.
  -- Do not consume the member's local visit on behalf of that proxy.
  if external && l.view.isMember loc then return l
  let id := if loc.isEmpty then "" else l.keys[loc]?.getD ""
  if l.seen.contains id then return l
  match fuel with
  | 0 => throw ⟨"EINVALIDTREE","Linked traversal exceeded inventory"⟩
  | fuel + 1 =>
    let mut layout := {l with seen := l.seen.insert id}
    let parent := if external then base id else loc
    let branch := l.view.out loc
    for (deps,store,optional) in edgeGroups branch.dirs branch.deps branch.optional do
      for child in deps do
        layout ← process layout child store fuel
        layout ← layout.connect parent loc child store optional
    return layout

def layout (g : View) (keys : Graph.Map String) : Except Graph.Error Layout := do
  let mut out : Layout := {view := g,keys}
  for loc in g.members do out ← out.member loc
  for loc in g.external do out ← out.store loc
  out ← out.bundles
  for loc in "" :: g.members do out ← process out loc false (g.tree.nodes.size + 1)
  return out

end Vnpm.Install.Isolated
