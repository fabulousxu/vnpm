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

def Progress.track (state : Progress) (pkg : Json) : Option Progress :=
  let key := nameKey pkg "name" ++ nameKey pkg "version"
  if state.seen.contains key then none else
    some ⟨state.seen.insert key, state.count + if valid (pkg.get "funding") then 1 else 0⟩

def details (pkg : Json) (root := false) : Json := Id.run do
  let mut info := Json.obj []
  let version := pkg.get "version"
  let funding := pkg.get "funding"
  if truthy version then info := info.set "version" version
  if truthy funding && (root || valid funding) then info := info.set "funding" (normalize funding)
  return info

def combine (a b : Json) : Json :=
  b.fields.foldl (fun result field => result.set field.1 field.2) a

/-- Mark all immediate dependencies before descending. Funded descendants of
    an unfunded package are promoted behind the parent's direct dependencies. -/
def collect (tree : Tree) (allowed : Locations) (loc : String) (progress : Progress) :
    Nat → Except Error (Json × Progress)
  | 0 => .error ⟨"", "funding traversal limit exceeded"⟩
  | fuel + 1 => do
    let mut state := progress
    let mut children := #[]
    for edge in tree.edgesOut loc do
      let some dest := edge.dest.bind tree.node? | continue
      let some node := tree.node? dest.target | continue
      if !allowed.isEmpty && !allowed.contains node.location then continue
      let some tracked := state.track node.pkg | continue
      state := tracked
      children := children.push node
    let mut direct := Json.obj []
    let mut trailing := Json.obj []
    for n in children do
      let (sub, next) ← collect tree allowed n.location state fuel
      state := next
      let info := details n.pkg
      if valid (info.get "funding") then
        let value := if sub.fields.isEmpty then info else info.set "dependencies" sub
        direct := direct.set (nameKey n.pkg "name") value
      else trailing := combine trailing sub
    return (Json.object (combine direct trailing).fields, state)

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
