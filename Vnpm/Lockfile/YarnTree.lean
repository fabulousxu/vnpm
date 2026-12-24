import Vnpm.Lockfile.Yarn
import Vnpm.Lockfile.Consistent
import Vnpm.Install.Diff

namespace Vnpm.Lockfile.Yarn

open Graph Package.Update

def agree (prev next : Json) (key : String) : Option Bool := do
  let a ← (prev.get? key).filter truthy
  let b ← (next.get? key).filter truthy
  return a == b

def compareFields := ["integrity","resolved","version"]

def compatible (prev next : Json) : Bool :=
  (compareFields.findSome? (agree prev next)).getD true

inductive Merge (α : Type) where
  | defer | append (prior : α) | skip | adopt (entry : α) | redirect (prior : α)
  deriving Repr, DecidableEq

def route {α : Type} : Option α → Option (α × Bool) → Merge α
  | none, none => .defer
  | some i, none => .append i
  | _, some (_,false) => .skip
  | none, some (j,true) => .adopt j
  | some i, some (_,true) => .redirect i

def nodeData (opts : Graph.Options) (n : Node) : Json := Id.run do
  let mut data := Json.obj []
  for k in ["dependencies","optionalDependencies"] do
    if let some value := (n.pkg.get? k).filter truthy then data := data.set k value
  if !n.version.isEmpty then data := data.set "version" (.str n.version)
  if !n.resolved.isEmpty then data := data.set "resolved" (.str (relativeResolution opts n))
  if !n.integrity.isEmpty then data := data.set "integrity" (.str n.integrity)
  return data

def Table.extend (t : Table) (i : Nat) (specs : List String) (register : Bool) : Table :=
  match t.groups[i]? with
  | none => t
  | some e =>
    let entry := {e with specs := (e.specs ++ specs).eraseDups}
    {t with groups := t.groups.setIfInBounds i entry,
            index := if register then specs.foldl (fun a s => a.insert s i) t.index else t.index}

/-- First shallow occurrence wins in a conflict. New aliases discovered
    after a match join that group without introducing a new lookup key. -/
def Table.merge (t : Table) (specs : List String) (data : Json) : Table := Id.run do
  let mut t := t
  let mut prior := none
  let mut fresh := #[]
  for s in specs do
    let found := t.index[s]?.map fun j =>
      (j,t.groups[j]?.any fun prev => compatible prev.data data)
    match route prior found with
    | .defer => fresh := fresh.push s
    | .append i => t := t.extend i [s] false
    | .skip => continue
    | .redirect i => t := t.extend i [s] true
    | .adopt j =>
      prior := some j
      t := t.extend j fresh.toList true
      fresh := #[]
  let some i := prior | return if fresh.isEmpty then t else t.push ⟨fresh.toList.eraseDups,data⟩
  let some group := t.groups[i]? | return t
  let combined := data.fields.foldl (fun p (k, v) => p.set k v) group.data
  return {t with groups := t.groups.setIfInBounds i {group with data := combined}}

def incomingSpecs (t : Tree) (loc : String) (n : Node) : List String :=
  (t.edgesIn loc).map fun e => n.name ++ "@" ++ e.spec

def memberNames (n : Node) : List String :=
  ["dependencies","optionalDependencies"].flatMap fun key =>
    neededNames (((n.pkg.get key).fields).map Prod.fst)

/-- One batch covers traversal and entry formatting. All node names
    are included if any sibling comparison might need locale data.
    Merging can combine incoming specs from different nodes. -/
def treeNames (tree : Tree) : List String :=
  let pairs := tree.nodes.toList
  neededNames (pairs.map fun (_,n) => n.name) ++
    neededNames (pairs.flatMap fun (loc,n) => incomingSpecs tree loc n) ++
    pairs.flatMap fun (_,n) => memberNames n

def fromTree (tree : Tree) (order : Option NameOrder.Table := none) : Except Graph.Error Table := do
  let idx := Install.Diff.index tree
  let mut table : Table := {}
  let mut queue := #[""]
  for i in [:tree.nodes.size] do
    let some loc := queue[i]? | break
    let some n := tree.node? loc | throw ⟨"EINVALIDTREE", "Missing yarn node " ++ loc⟩
    let some specs := ordered? order (incomingSpecs tree loc n) id |
      throw ⟨"EINSTALL","Incomplete Yarn spec ordering"⟩
    table := table.merge specs (nodeData tree.opts n)
    let children := idx.children[loc]?.getD [] ++ idx.files[loc]?.getD []
    let some byName := ordered? order (children.filterMap tree.node?) (·.name) |
      throw ⟨"EINSTALL","Incomplete Yarn child ordering"⟩
    let sorted := byName.mergeSort fun a b => Resolver.depth tree a <= Resolver.depth tree b
    queue := queue ++ (sorted.map (·.location)).toArray
  if queue.size > tree.nodes.size then throw ⟨"EINVALIDTREE", "Yarn traversal exceeded inventory"⟩
  return table

end Vnpm.Lockfile.Yarn
