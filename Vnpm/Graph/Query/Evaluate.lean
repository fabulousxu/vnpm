import Vnpm.Graph.Query.Outdated
import Vnpm.Archive.PackageOrder
import Vnpm.Graph.Query.Subject
import Vnpm.Graph.Explain
import Vnpm.Graph.Flags

namespace Vnpm.Graph.Query

structure Context where
  tree : Tree
  inventory : List Subject
  missing : List String
  links : Map (List String)
  children : Map (List String)
  virtual : Bool

def addChild (m : Map (List String)) (parent child : String) :=
  m.alter parent (fun xs => some (child :: xs.getD []))

/-- Missing edges are selectable synthetic nodes. Their private keys contain
    a NUL so they cannot collide with a real path or leak into the inventory. -/
def context (tree : Tree) (virtual := false) : Context := Id.run do
  let mut nodes := tree.nodes
  let mut flags := tree.flags
  let mut incoming := tree.incoming
  let mut missing := #[]
  let mut links := {}
  let mut children := {}
  for n in tree.all do
    if let some target := n.link then
      links := addChild links target n.location
      children := addChild children n.location target
    if n.isTop then
      if let some parent := n.resolveParent then children := addChild children parent n.location
    for edge in tree.edgesOut n.location do
      if let some dest := edge.dest then children := addChild children n.location dest
      if edge.problem != some .missing then continue
      let loc := "\x00" ++ toString missing.size
      let pkg := Package.Normalize.common (.obj [("name", .str edge.name), ("version", .str edge.spec)]) true
      let node : Node := { location := loc, name := edge.name, path := "", realpath := "", pkg }
      nodes := nodes.insert loc node
      incoming := incoming.insert loc [edge]
      flags := flags.insert loc {extraneous := true, dev := true, peer := true, optional := true, devOptional := true}
      missing := missing.push loc
  return {
    tree := {tree with nodes, flags, incoming, appendState := none}
    inventory := tree.order.map Subject.node
    missing := missing.toList, links, children, virtual
  }

def synthetic (loc : String) := loc.startsWith "\x00"

def parents (ctx : Context) (n : Node) : List String := Id.run do
  let fromEdges := (ctx.tree.edgesIn n.location).map (·.src)
  if n.isTop && !n.inStore then
    if let some parent := n.resolveParent then
      if (ctx.links[n.location]?.getD []).any (fun link =>
          (ctx.tree.node? link).any (·.parent == some parent)) then return parent :: fromEdges
  return fromEdges

def hasParent (ctx : Context) (prev : Locations) (loc : String) : Bool :=
  (ctx.tree.node? loc).any fun n => (parents ctx n).any prev.contains

def closure (ctx : Context) (seeds : List String) (next : String → List String) :
    Except Error Locations :=
  Walk.reachableFrom next (seeds.foldl Walk.Queue.push {}) ctx.tree.nodes.size

def combine (ctx : Context) (op : String) (prev next : List Subject) : Except Error (List Subject) := do
  if op.isEmpty || op == "+" then return next
  let target := fun loc => (ctx.tree.node? loc).map Node.target
  if op == "~" then
    let origins := prev.flatMap fun item => (ctx.tree.edgesIn item.location).filterMap fun e => target e.src
    let ps := Std.HashSet.ofList origins
    let excluded := Std.HashSet.ofList prev
    return next.filter (fun item => !excluded.contains item && hasParent ctx ps item.location)
  let ps := Std.HashSet.ofList (prev.filterMap fun item => target item.location)
  if op == ">" then return next.filter fun item => hasParent ctx ps item.location
  let seeds := ctx.tree.order.filter (hasParent ctx ps)
  let reachable ← closure ctx seeds (fun loc => ctx.children[loc]?.getD [])
  return next.filter fun item =>
    let loc := item.location
    reachable.contains loc || (synthetic loc &&
      (hasParent ctx ps loc || (ctx.tree.edgesIn loc).any (fun e => reachable.contains e.src)))

/-- Siblings inspect incoming edges even when there are no candidates.
    A descendant search reaches linksIn only after failing to find a parent. -/
def relate (ctx : Context) (op : String) (prev next : List Subject) : Except Error (List Subject) := do
  if op.isEmpty || op == "+" then return next
  if op == "~" then Subject.require prev "edgesIn"
  else if !next.isEmpty then Subject.require prev "isLink"
  if !prev.isEmpty || op == " " then Subject.require next "isTop"
  let kept ← combine ctx op prev next
  if op == " " && next.any Subject.fromSelector then
    let selected := Std.HashSet.ofList kept
    if next.any (fun item => item.fromSelector && !selected.contains item) then
      throw ⟨"", "node.linksIn is not iterable"⟩
  return kept

def filterNodes (ctx : Context) (items : List Subject) (field : String)
    (keep : Node → Bool) (memberName : Option String := none) : Except Error (List Subject) := do
  Subject.require items field memberName
  return items.filter fun item => !item.fromSelector && (ctx.tree.node? item.location).any keep

def hasFlag (kind : String) (f : Flags) : Bool :=
  match kind with
  | "dev" => f.dev
  | "optional" => f.optional
  | "peer" => f.peer
  | _ => false

/-- The class of a transitive dependency also reflects the kinds of all
    incoming paths. A shared production node can simultaneously be .dev. -/
def byKind (ctx : Context) (items : List Subject) (kind : String) : Except Error (List Subject) := do
  let t := ctx.tree
  match kind with
  | "prod" =>
    Subject.require items "dev"
    return items.filter (fun item => item.fromSelector || !(t.flagsAt item.location).dev)
  | "workspace" => filterNodes ctx items "isWorkspace" (·.workspace)
  | "bundled" => filterNodes ctx items "inBundle" (fun n => (Bundle.bundler t n.location).isSome)
  | "dev" | "optional" | "peer" =>
    Subject.require items kind
    let seeds := t.order.filter fun loc =>
      hasFlag kind (t.flagsAt loc) || (t.edgesIn loc).any (fun e => e.kind.label == kind)
    let set ← closure ctx seeds (fun loc => (t.edgesOut loc).filterMap (·.dest))
    return items.filter fun item =>
      if item.fromSelector then
        (t.edgesIn item.location).any (fun e => e.kind.label == kind || set.contains e.src)
      else set.contains item.location || hasFlag kind (t.flagsAt item.location)
  | _ => throw ⟨"EQUERYNODEPTYPE", "`." ++ kind ++ "` is not a supported dependency type."⟩

def byType (ctx : Context) (items : List Subject) (kind : String) : Except Error (List Subject) := do
  if kind.isEmpty then return items
  let mut results := #[]
  for item in items do
    item.access "edgesIn"
    for edge in ctx.tree.edgesIn item.location do
      match Package.Spec.parse ⟨ctx.tree.opts.root, ctx.tree.opts.home⟩ (edge.name ++ "@" ++ edge.spec) with
      | .error e => throw ⟨e.code, e.message⟩
      | .ok spec =>
        if (kind == "registry" && spec.registry) || spec.type == kind then
          results := results.push ((edge.dest.map Subject.node).getD .absent)
  return results.toList

def byPseudo (ctx : Context) (scope : Option Subject) (items : List Subject) (name value : String) :
    Except Error (List Subject) := do
  let t := ctx.tree
  match name with
  | "empty" => filterNodes ctx items "edgesOut" (fun n => (t.edgesOut n.location).isEmpty) (some "size")
  | "extraneous" => filterNodes ctx items "extraneous" (fun n => (t.flagsAt n.location).extraneous)
  | "invalid" =>
    Subject.require items "edgesIn"
    return items.filter (fun item => (t.edgesIn item.location).any (fun e => e.problem == some .invalid))
  | "link" => filterNodes ctx items "isLink" (fun n => n.isLink || (n.isTop && !n.isRoot && !synthetic n.location))
  | "overridden" => filterNodes ctx items "overridden" (Listing.overridden t)
  | "path" =>
    if value.isEmpty then return items
    let pattern := Config.Path.absolute t.opts.root value
    items.filterM fun item => do
      item.access "realpath" (some "replace")
      if synthetic item.location then throw (Vulnerable.readError "null" "replace")
      return (t.node? item.location).any fun n => Glob.path pattern n.realpath
  | "private" => filterNodes ctx items "package" (fun n => Package.Update.truthy (n.pkg.get "private")) (some "private")
  | "root" =>
    if items.isEmpty then return []
    let root ← Subject.root scope
    return items.filter (fun item => some item == root)
  | "scope" => return items.filter (fun item => some item == scope)
  | "type" => byType ctx items value
  | "deduped" => filterNodes ctx items "target" (fun n => (t.edgesIn n.target).length > 1) (some "edgesIn")
  | _ => throw ⟨"EQUERYNOPSEUDO", "`:" ++ name ++ "` is not a supported pseudo selector."⟩

/-- One registry lookup per name and per evaluation of a selector group.
    Nested selectors have their own caches but share node annotations. -/
structure EvalState where
  generation : Nat := 0
  cache : Map (List Updates.Release) := {}
  bulk : Option Json := none
  annotations : Std.HashMap Subject Json := {}
  events : Array (Option String) := #[]

abbrev Lookup (m : Type → Type) := String → m (Except Error (List Updates.Release) × String)
abbrev Advisories (m : Type → Type) := Array (Option String) → Json → m (Json × String)
abbrev EvalM (m : Type → Type) := ExceptT Error (StateT EvalState m)
abbrev Eval (m : Type → Type) := Option Subject → List Subject → Groups → EvalM m (List Subject)

variable {m : Type → Type} [Monad m]

def checked {α : Type} : Except Error α → EvalM m α
  | .ok x => pure x
  | .error e => throw e

def annotation (state : EvalState) (item : Subject) : Json :=
  state.annotations[item]?.getD (if synthetic item.location then .obj [("missing", .bool true)] else .obj [])

def annotate (state : EvalState) (item : Subject) (data : Json) : EvalState :=
  {state with annotations := state.annotations.insert item data}

def available (fetch : Lookup m) (name : String) : EvalM m (List Updates.Release) := do
  if let some versions := (← get).cache[name]? then return versions
  let (response, log) ← liftM (fetch name)
  if !log.isEmpty then modify fun s => {s with events := s.events.push (some log)}
  let versions ← checked response
  modify fun s => {s with cache := s.cache.insert name versions}
  return versions

/-- The CLI response and the version context observe the same registration
    order. On disk, loading a scoped workspace link takes an extra directory read. -/
def incoming (ctx : Context) (loc : String) : List Edge :=
  let edges := ctx.tree.edgesIn loc
  let rank := fun edge =>
    let base := Explain.registration ctx.tree edge
    let isScoped := (ctx.tree.node? edge.src).any (fun n => n.isTop && n.packageName.startsWith "@")
    2 * base + if isScoped then 1 else 0
  if ctx.virtual then edges else edges.mergeSort (fun a b => rank a ≤ rank b)

def outdated (ctx : Context) (fetch : Lookup m) (items : List Subject) (kind : String) : EvalM m (List Subject) :=
  items.filterM fun item => do
    checked (item.access "isProjectRoot" (some "private"))
    let loc := item.location
    let some n := ctx.tree.node? loc | return false
    if n.isRoot || synthetic loc || Package.Update.truthy (n.pkg.get "private") then return false
    let versions ← available fetch n.name
    let data := annotation (← get) item
    let edges := incoming ctx loc
    let (matched, next) ← checked (Updates.inspect n edges kind versions data)
    modify fun s => annotate s item next
    return matched

/-- A nested selector can reuse the outer advisory response. A request
    performed by a child does not replace its parent's cached value. -/
def vulnerable (ctx : Context) (lookup : Option (Advisories m))
    (items : List Subject) (conditions : List Condition) : EvalM m (List Subject) := do
  if items.isEmpty then return []
  let data ← match (← get).bulk with
    | some packet => pure packet
    | none => do
      let some request := lookup | throw ⟨"", "Registry metadata is required for :vuln"⟩
      checked (Subject.require items "isProjectRoot" (some "private"))
      let body := Vulnerable.payload (items.filterMap (ctx.tree.node? ·.location))
      let (packet,log) ← liftM (request (← get).events body)
      if !log.isEmpty then modify fun s => {s with events := s.events.push (some log)}
      modify fun s => {s with bulk := some packet}
      pure packet
  items.filterM fun item => do
    checked (item.access "name")
    let loc := item.location
    let some n := ctx.tree.node? loc | return false
    let issues ← checked (Vulnerable.inspect data n conditions)
    if issues.isEmpty then return false
    let note := Json.obj [("advisories",.arr issues)]
    modify fun s => annotate s item note
    return true

def evaluateOne (ctx : Context) (fetch : Lookup m) (lookup : Option (Advisories m))
    (scope : Option Subject) (items : List Subject)
    (selector : Selector) (recurse : Eval m) : EvalM m (List Subject) := do
  match selector with
  | .all => return items
  | .id name => checked (filterNodes ctx items "name" (fun n => n.name == name || n.packageName == name) (some "name"))
  | .dep kind => checked (byKind ctx items kind)
  | .attribute matcher => checked (filterNodes ctx items "package" (fun n => matcher.test n.pkg)
      (some (Subject.packageField matcher)))
  | .version test =>
    if test.expression.isEmpty then
      modify fun s => {s with events := s.events.push none}
      return items
    let some r := SemVer.Range.parse test.expression |
      throw ⟨"EQUERYINVALIDSEMVER", "`" ++ test.expression ++ "` is not a valid semver version or range"⟩
    items.filterM fun item => do
      checked (item.access "package" (some (Subject.packageField test.matcher)))
      let some n := ctx.tree.node? item.location | return false
      checked (test.test r n.pkg)
  | .vuln conditions => vulnerable ctx lookup items conditions
  | .pseudo "missing" _ =>
    let (created,generation) ← checked (Subject.instantiate ctx.tree ctx.missing scope (← get).generation)
    modify fun s => {s with generation}
    return created
  | .pseudo "outdated" kind => outdated ctx fetch items kind
  | .pseudo name value => checked (byPseudo ctx scope items name value)
  | .nested name groups =>
    if name == "has" then
      items.filterM fun loc => do return !(← recurse (some loc) [loc] groups).isEmpty
    else
      let inner ← recurse none items groups
      if name == "is" then return inner
      let excluded := Std.HashSet.ofList inner
      return items.filter (!excluded.contains ·)

/-- The first group starts with the caller's items. A later group starts
    empty, but its first simple selector can still read the caller's items.
    An explicit combinator always takes candidates from the inventory. -/
inductive Input where
  | empty | initial | inventory | current
  deriving DecidableEq, Repr

def groupStart (first : Bool) : Input := if first then .initial else .empty

def candidatesFor (first : Bool) (relation : String) : Input :=
  if !relation.isEmpty then .inventory else if first then .initial else .current

def Input.items {α : Type} (initial inventory current : List α) : Input → List α
  | .empty => []
  | .initial => initial
  | .inventory => inventory
  | .current => current

def evaluate (ctx : Context) (fetch : Lookup m) (lookup : Option (Advisories m)) : Nat → Eval m
  | 0 => fun _ _ _ => throw ⟨"", "selector evaluation depth exceeded"⟩
  | fuel + 1 => fun scope initial groups => do
    let parentCache := (← get).cache
    let parentBulk := (← get).bulk
    modify fun s => {s with cache := {}}
    let mut results := #[]
    let mut seen : Std.HashSet Subject := {}
    let inventory := ctx.inventory
    for (group, gi) in groups.zipIdx do
      let mut current := (groupStart (gi == 0)).items initial inventory []
      for ((op, atom), i) in group.zipIdx do
        let candidates := (candidatesFor (i == 0) op).items initial inventory current
        let next ← evaluateOne ctx fetch lookup scope candidates atom (evaluate ctx fetch lookup fuel)
        current ← checked (relate ctx op current next)
      for loc in current do
        if !seen.contains loc then
          results := results.push loc
          seen := seen.insert loc
    modify fun s => {s with cache := parentCache,bulk := parentBulk}
    return results.toList

def locationKey (loc : String) := if synthetic loc then "undefined" else loc

/-- The selector engine sorts locations separately for each scope. Use the
    original sequence for equal English ranks, including synthetic nodes. -/
def sortLocations {α : Type} (key : α → String) (items : List α) : Option Json → Option (List α)
  | none => some (Collate.sortBy items key)
  | some reply => Archive.PackageOrder.applyReply .workspace items reply

abbrev Collation (m : Type → Type) := List String → m (Except String Json)

def orderItems {α : Type} (key : α → String) (items : List α)
    (collate : Option (Collation m)) : EvalM m (List α) := do
  let reply ← match collate with
    | none => pure none
    | some request => do
      if items.any (fun loc => Archive.PackageOrder.needed .workspace (key loc)) then
        match ← liftM (request (items.map key)) with
        | .ok reply => pure (some reply)
        | .error msg => throw ⟨"", msg⟩
      else pure none
  let some result := sortLocations key items reply |
    throw ⟨"", "Invalid query rank count or bounds"⟩
  return result

def ordered (items : List String) (collate : Option (Collation m)) : EvalM m (List String) :=
  orderItems locationKey items collate

def selectWith (ctx : Context) (fetch : Lookup m) (scope query : String)
    (lookup : Option (Advisories m) := none) (collate : Option (Collation m) := none) :
    EvalM m (List Subject) := do
  let groups ← checked (parse query)
  let items ← evaluate ctx fetch lookup (query.length + 1) (some (.node scope)) ctx.inventory groups
  if items.length > 1 then checked (Subject.require items "location")
  orderItems (fun item => locationKey item.location) items collate

def selectWithWarnings (ctx : Context) (scope query : String) : EStateM Error Nat (List String) :=
  fun n =>
    let localOnly : Lookup Id := fun _ => (.error ⟨"", "Registry metadata is required for :outdated"⟩, "")
    let (result, state) := Id.run ((selectWith ctx localOnly scope query).run.run {})
    match result.bind (fun items => items.mapM Subject.targetLocation) with
    | .ok items => .ok items (n + state.events.size)
    | .error e => .error e (n + state.events.size)

def select (ctx : Context) (scope query : String) : Except Error (List String) :=
  match selectWithWarnings ctx scope query 0 with
  | .ok items _ => .ok items
  | .error e _ => .error e

end Vnpm.Graph.Query
