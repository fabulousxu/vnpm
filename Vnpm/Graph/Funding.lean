import Vnpm.Graph.Walk

namespace Vnpm.Graph.Funding

open Package.Update

def normalizeOne : Json → Json
  | .str url => .obj [("url", .str url)]
  | value => value

def normalize : Json → Json
  | .arr sources => .arr (sources.map normalizeOne)
  | value => if truthy value then normalizeOne value else .null

def http (url : String) : Bool :=
  (Config.url? url).any fun parsed => parsed.startsWith "https://" || parsed.startsWith "http://"

def validOne (value : Json) : Bool :=
  http ((normalizeOne value).text "url")

def valid : Json → Bool
  | .arr entries => entries.all validOne
  | value => validOne value

def sources (funding : Json) : List Json :=
  match normalize funding with
  | .arr entries => entries.filter validOne
  | value => [value].filter validOne

def nameKey (pkg : Json) (field : String) : String :=
  ((pkg.get? field).map Inspect.asString).getD "undefined"

structure Progress where
  seen : Std.HashSet String := {}
  count : Nat := 0

def Progress.visit (state : Progress) (key : String) (funded : Bool) : Option Progress :=
  if state.seen.contains key then none else
    some ⟨state.seen.insert key, state.count + if funded then 1 else 0⟩

def Progress.track (state : Progress) (pkg : Json) : Option Progress :=
  state.visit (nameKey pkg "name" ++ nameKey pkg "version") (valid (pkg.get "funding"))

def details (pkg : Json) (root := false) : Json := Id.run do
  let mut info := Json.obj []
  let version := pkg.get "version"
  let funding := pkg.get "funding"
  if truthy version then info := info.set "version" version
  if truthy funding && (root || valid funding) then info := info.set "funding" (normalize funding)
  return info

def combine (a b : Json) : Json :=
  b.fields.foldl (fun result field => result.set field.1 field.2) a

structure Child where
  id : String
  name : String
  version : String
  funded : Bool
  info : Json

def Child.key (n : Child) := n.name ++ n.version

/-- CLI output carries nested JSON. The programmatic API needs a
    postorder table of references so JS can retain the caller's objects. -/
structure View (α β : Type) where
  children : String → List Child
  empty : α
  merge : α → Child → α → β → α × β

def claim (acc : List Child × Progress) (n : Child) : List Child × Progress :=
  match acc.2.visit n.key n.funded with
  | none => acc
  | some next => (n :: acc.1, next)

def siblings (children : List Child) (progress : Progress) : List Child × Progress :=
  let (items,seen) := children.foldl claim ([],progress)
  (items.reverse,seen)

/-- Mark all immediate dependencies before descending. Identity is the
    concatenation used by libnpmfund, including its possible collisions. -/
def walk (view : View α β) (loc : String) (progress : Progress) (table : β) :
    Nat → Except Error (α × Progress × β)
  | 0 => .error ⟨"", "funding traversal limit exceeded"⟩
  | fuel + 1 => do
    let (children,seen) := siblings (view.children loc) progress
    let mut state := seen
    let mut entries := table
    let mut result := view.empty
    for n in children do
      let (sub,next,updated) ← walk view n.id state entries fuel
      state := next
      let (group,more) := view.merge result n sub updated
      result := group
      entries := more
    return (result,state,entries)

structure Level where
  direct : Json := .obj []
  trailing : Json := .obj []

def Level.entries (g : Level) := Json.object (combine g.direct g.trailing).fields

def Level.attach (g : Level) (name : String) (item : Json) := {g with direct := g.direct.set name item}
def Level.promote (g : Level) (sub : Level) := {g with trailing := combine g.trailing sub.entries}

def localView (tree : Tree) (allowed : Locations) : View Level Unit where
  children := fun loc => (tree.edgesOut loc).filterMap fun edge => do
    let dest ← edge.dest.bind tree.node?
    let node ← tree.node? dest.target
    guard (allowed.isEmpty || allowed.contains node.location)
    let pkg := node.pkg
    return ⟨node.location,nameKey pkg "name",nameKey pkg "version",valid (pkg.get "funding"),details pkg⟩
  empty := {}
  merge := fun g n sub _ =>
    if n.funded then
      let deps := sub.entries
      let value := if deps.fields.isEmpty then n.info else n.info.set "dependencies" deps
      (g.attach n.name value,())
    else (g.promote sub,())

def collect (tree : Tree) (allowed : Locations) (loc : String) (progress : Progress)
    (fuel : Nat) : Except Error (Json × Progress) := do
  let (level,state,_) ← walk (localView tree allowed) loc progress () fuel
  return (level.entries,state)

def readTree (tree : Tree) (selected : List String := []) : Except Error Json := do
  let some root := tree.node? "" | throw ⟨"", "missing tree root"⟩
  let allowed ← Walk.reachable tree selected
  let (deps, state) ← collect tree allowed "" {} (tree.nodes.size + 1)
  let name := if root.packageName.isEmpty then root.name else root.packageName
  let result := Json.obj [("length", .num state.count), ("name", .str name)]
  return (combine result (details root.pkg true)).set "dependencies" deps

def metadata (tree : Tree) (spec : Package.Spec.Result) : Option Json := Id.run do
  if let .path p := spec.source then
    if !p.archive then return (tree.all.find? (·.path == p.fetch)).map Node.pkg
  let some name := spec.request.name | return none
  let mut best : Option (SemVer.Version × Json) := none
  for n in tree.all do
    if n.name != name then continue
    let some version := SemVer.parse (n.pkg.text "version") | continue
    if best.all (fun other => SemVer.cmp version other.1 == .gt) then best := some (version, n.pkg)
  return best.map Prod.snd

end Vnpm.Graph.Funding
