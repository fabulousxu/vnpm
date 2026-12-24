import Vnpm.Graph.Query.Outdated
import Vnpm.Archive.PackageOrder
import Vnpm.Graph.Query.Match
import Vnpm.Graph.Query.Vulnerable
import Vnpm.Graph.Explain
import Vnpm.Graph.Flags

namespace Vnpm.Graph.Query

structure Context where
  tree : Tree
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
  return {tree := {tree with nodes, flags, incoming, appendState := none}, missing := missing.toList, links, children, virtual}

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

def combine (ctx : Context) (op : String) (prev next : List String) : Except Error (List String) := do
  if op.isEmpty || op == "+" then return next
  let target := fun loc => (ctx.tree.node? loc).map Node.target
  if op == "~" then
    let origins := prev.flatMap fun loc => (ctx.tree.edgesIn loc).filterMap fun e => target e.src
    let ps := Std.HashSet.ofList origins
    let excluded := Std.HashSet.ofList prev
    return next.filter (fun loc => !excluded.contains loc && hasParent ctx ps loc)
  let ps := Std.HashSet.ofList (prev.filterMap target)
  if op == ">" then return next.filter (hasParent ctx ps)
  let seeds := ctx.tree.order.filter (hasParent ctx ps)
  let reachable ← closure ctx seeds (fun loc => ctx.children[loc]?.getD [])
  return next.filter fun loc => reachable.contains loc || (synthetic loc &&
    (hasParent ctx ps loc || (ctx.tree.edgesIn loc).any (fun e => reachable.contains e.src)))

def filterNodes (ctx : Context) (items : List String) (keep : Node → Bool) :=
  items.filter fun loc => (ctx.tree.node? loc).any keep

def hasFlag (kind : String) (f : Flags) : Bool :=
  match kind with
  | "dev" => f.dev
  | "optional" => f.optional
  | "peer" => f.peer
  | _ => false

/-- The class of a transitive dependency also reflects the kinds of all
    incoming paths. A shared production node can simultaneously be .dev. -/
def byKind (ctx : Context) (items : List String) (kind : String) : Except Error (List String) := do
  let t := ctx.tree
  match kind with
  | "prod" => return items.filter (fun loc => !(t.flagsAt loc).dev)
  | "workspace" => return filterNodes ctx items (·.workspace)
  | "bundled" => return items.filter (fun loc => (Bundle.bundler t loc).isSome)
  | "dev" | "optional" | "peer" =>
    let seeds := t.order.filter fun loc =>
      hasFlag kind (t.flagsAt loc) || (t.edgesIn loc).any (fun e => e.kind.label == kind)
    let set ← closure ctx seeds (fun loc => (t.edgesOut loc).filterMap (·.dest))
    return items.filter fun loc => set.contains loc || hasFlag kind (t.flagsAt loc)
  | _ => throw ⟨"EQUERYNODEPTYPE", "`." ++ kind ++ "` is not a supported dependency type."⟩

def byType (ctx : Context) (items : List String) (kind : String) : Except Error (List String) := do
  if kind.isEmpty then return items
  let mut results := #[]
  for loc in items do
    for edge in ctx.tree.edgesIn loc do
      match Package.Spec.parse ⟨ctx.tree.opts.root, ctx.tree.opts.home⟩ (edge.name ++ "@" ++ edge.spec) with
      | .error e => throw ⟨e.code, e.message⟩
      | .ok spec =>
        if (kind == "registry" && spec.registry) || spec.type == kind then
          if let some dest := edge.dest then results := results.push dest
  return results.toList

def byPseudo (ctx : Context) (scope : Option String) (items : List String) (name value : String) :
    Except Error (List String) := do
  let t := ctx.tree
  match name with
  | "empty" => return items.filter (fun loc => (t.edgesOut loc).isEmpty)
  | "extraneous" => return items.filter (fun loc => (t.flagsAt loc).extraneous)
  | "invalid" => return items.filter (fun loc => (t.edgesIn loc).any (fun e => e.problem == some .invalid))
  | "link" => return filterNodes ctx items (fun n => n.isLink || (n.isTop && !n.isRoot && !synthetic n.location))
  | "missing" => return ctx.missing
  | "overridden" => return filterNodes ctx items (Listing.overridden t)
  | "path" =>
    if value.isEmpty then return items
    let pattern := Config.Path.absolute t.opts.root value
    return filterNodes ctx items (fun n => Glob.path pattern n.realpath)
  | "private" => return filterNodes ctx items (fun n => Package.Update.truthy (n.pkg.get "private"))
  | "root" => return items.filter (fun loc => scope.isSome && loc.isEmpty)
  | "scope" => return items.filter (fun loc => some loc == scope)
  | "type" => byType ctx items value
  | "deduped" => return filterNodes ctx items (fun n => (t.edgesIn n.target).length > 1)
  | _ => throw ⟨"EQUERYNOPSEUDO", "`:" ++ name ++ "` is not a supported pseudo selector."⟩

/-- One registry lookup per name and per evaluation of a selector group.
    Nested selectors have their own caches but share node annotations. -/
structure EvalState where
  cache : Map (List Updates.Release) := {}
  bulk : Option Json := none
  annotations : Map Json := {}
  events : Array (Option String) := #[]

abbrev Lookup (m : Type → Type) := String → m (Except Error (List Updates.Release) × String)
abbrev Advisories (m : Type → Type) := Array (Option String) → Json → m (Json × String)
abbrev EvalM (m : Type → Type) := ExceptT Error (StateT EvalState m)
abbrev Eval (m : Type → Type) := Option String → List String → Groups → EvalM m (List String)

variable {m : Type → Type} [Monad m]

def checked {α : Type} : Except Error α → EvalM m α
  | .ok x => pure x
  | .error e => throw e

def annotation (state : EvalState) (loc : String) : Json :=
  state.annotations[loc]?.getD (if synthetic loc then .obj [("missing", .bool true)] else .obj [])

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

def outdated (ctx : Context) (fetch : Lookup m) (items : List String) (kind : String) : EvalM m (List String) :=
  items.filterM fun loc => do
    let some n := ctx.tree.node? loc | return false
    if n.isRoot || synthetic loc || Package.Update.truthy (n.pkg.get "private") then return false
    let versions ← available fetch n.name
    let data := annotation (← get) loc
    let edges := incoming ctx loc
    let (matched, next) ← checked (Updates.inspect n edges kind versions data)
    modify fun s => {s with annotations := s.annotations.insert loc next}
    return matched

/-- A nested selector can reuse the outer advisory response. A request
    performed by a child does not replace its parent's cached value. -/
def vulnerable (ctx : Context) (lookup : Option (Advisories m))
    (items : List String) (conditions : List Condition) : EvalM m (List String) := do
  if items.isEmpty then return []
  let data ← match (← get).bulk with
    | some packet => pure packet
    | none => do
      let some request := lookup | throw ⟨"", "Registry metadata is required for :vuln"⟩
      let body := Vulnerable.payload (items.filterMap ctx.tree.node?)
      let (packet,log) ← liftM (request (← get).events body)
      if !log.isEmpty then modify fun s => {s with events := s.events.push (some log)}
      modify fun s => {s with bulk := some packet}
      pure packet
  items.filterM fun loc => do
    let some n := ctx.tree.node? loc | return false
    let issues ← checked (Vulnerable.inspect data n conditions)
    if issues.isEmpty then return false
    let note := Json.obj [("advisories",.arr issues)]
    modify fun s => {s with annotations := s.annotations.insert loc note}
    return true

def evaluateOne (ctx : Context) (fetch : Lookup m) (lookup : Option (Advisories m))
    (scope : Option String) (items : List String)
    (selector : Selector) (recurse : Eval m) : EvalM m (List String) := do
  match selector with
  | .all => return items
  | .id name => return filterNodes ctx items (fun n => n.name == name || n.packageName == name)
  | .dep kind => checked (byKind ctx items kind)
  | .attribute matcher => return filterNodes ctx items (fun n => matcher.test n.pkg)
  | .version test =>
    if test.expression.isEmpty then
      modify fun s => {s with events := s.events.push none}
      return items
    let some r := SemVer.Range.parse test.expression |
      throw ⟨"EQUERYINVALIDSEMVER", "`" ++ test.expression ++ "` is not a valid semver version or range"⟩
    items.filterM fun loc => do
      let some n := ctx.tree.node? loc | return false
      checked (test.test r n.pkg)
  | .vuln conditions => vulnerable ctx lookup items conditions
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
    let mut seen : Locations := {}
    for (group, gi) in groups.zipIdx do
      let mut current := (groupStart (gi == 0)).items initial ctx.tree.order []
      for ((op, atom), i) in group.zipIdx do
        let candidates := (candidatesFor (i == 0) op).items initial ctx.tree.order current
        let next ← evaluateOne ctx fetch lookup scope candidates atom (evaluate ctx fetch lookup fuel)
        current ← checked (combine ctx op current next)
      for loc in current do
        if !seen.contains loc then
          results := results.push loc
          seen := seen.insert loc
    modify fun s => {s with cache := parentCache,bulk := parentBulk}
    return results.toList

def locationKey (loc : String) := if synthetic loc then "undefined" else loc

/-- The selector engine sorts locations separately for each scope. Use the
    original sequence for equal English ranks, including synthetic nodes. -/
def sortLocations (items : List String) : Option Json → Option (List String)
  | none => some (Collate.sortBy items locationKey)
  | some reply => Archive.PackageOrder.applyReply .workspace items reply

abbrev Collation (m : Type → Type) := List String → m (Except String Json)

def ordered (items : List String) (collate : Option (Collation m)) : EvalM m (List String) := do
  let reply ← match collate with
    | none => pure none
    | some request => do
      if items.any (fun loc => Archive.PackageOrder.needed .workspace (locationKey loc)) then
        match ← liftM (request (items.map locationKey)) with
        | .ok reply => pure (some reply)
        | .error msg => throw ⟨"", msg⟩
      else pure none
  let some result := sortLocations items reply |
    throw ⟨"", "Invalid query rank count or bounds"⟩
  return result

def selectWith (ctx : Context) (fetch : Lookup m) (scope query : String)
    (lookup : Option (Advisories m) := none) (collate : Option (Collation m) := none) :
    EvalM m (List String) := do
  let groups ← checked (parse query)
  let items ← evaluate ctx fetch lookup (query.length + 1) (some scope) ctx.tree.order groups
  ordered items collate

def selectWithWarnings (ctx : Context) (scope query : String) : EStateM Error Nat (List String) :=
  fun n =>
    let localOnly : Lookup Id := fun _ => (.error ⟨"", "Registry metadata is required for :outdated"⟩, "")
    let (result, state) := Id.run ((selectWith ctx localOnly scope query).run.run {})
    match result with
    | .ok items => .ok items (n + state.events.size)
    | .error e => .error e (n + state.events.size)

def select (ctx : Context) (scope query : String) : Except Error (List String) :=
  match selectWithWarnings ctx scope query 0 with
  | .ok items _ => .ok items
  | .error e _ => .error e

end Vnpm.Graph.Query
