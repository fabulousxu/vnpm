import Vnpm.Audit.Analysis
import Vnpm.Runtime.AuditClient

namespace Vnpm.Runtime.AuditGraph

open Config Graph Registry HttpClient RegistryAPI Vnpm.Audit CLI

structure Cache where
  docs : Map Json := {}
  documents : Map Json := {}
  computed : Map Advisory := {}
  queued : Locations := {}

structure Session where
  cl : Client
  scope : Bulk.Scope
  groups : Bulk.Groups
  now : Int
  cache : IO.Ref Cache
  observer : Option AuditClient.Observer := none

def key (name : String) (src : Json) :=
  Advisory.cacheKey name (((src.get? "id").map Inspect.asString).getD "undefined")

def requested (groups : Bulk.Groups) (name : String) : Option Package.Spec.Request :=
  if groups.contains name && !name.isEmpty && (Package.Name.errors name).isEmpty then
    some ⟨name ++ "@*",some name,"*"⟩
  else none

/-- There are two different memory caches. The calculator reuses a
    finished lookup by name. The caller's packument cache distinguishes
    different registries and full vs. abbreviated metadata. -/
inductive Document where
  | memo (pack : Json)
  | lookup (req : Package.Spec.Request) (full : Bool) (key : String) (hit : Option Json)

def documentKey (cfg : Layers) (req : Package.Spec.Request) (full : Bool) :=
  Registry.Metadata.key (HttpClient.packumentRequest cfg req full).url full

def select (cfg : Layers) (groups : Bulk.Groups) (c : Cache) (name : String) : Option Document := do
  if let some pack := c.docs[name]? then return .memo pack
  let req ← requested groups name
  let full := (Registry.ReleasePolicy.cutoff cfg 0).isSome
  let k := documentKey cfg req full
  return .lookup req full k c.documents[k]?

def Document.lookupEvent : Document → Option FetchLog.Event
  | .memo _ => none
  | .lookup _ _ k previous => some (FetchLog.lookup k previous.isSome)

def Document.waits : Document → Bool
  | .lookup _ _ _ none => true
  | _ => false

def Session.start (s : Session) (label : String) : IO Unit := do
  if let some obs := s.observer then obs.start label

def Session.stop (s : Session) (label : String) : IO Unit := do
  if let some obs := s.observer then obs.stop label

def prepare (s : Session) (name : String) : Run Document := do
  let some plan := select s.cl.cfg s.groups (← s.cache.get) name |
    throw (commandError s.cl.cfg "EAUDIT" "Refusing a package outside the audit request")
  if let some event := plan.lookupEvent then
    s.start ("metavuln:packument:" ++ name)
    if let some emit := s.cl.report then emit event
  return plan

def loadDocument (session : Session) (name : String) (req : Package.Spec.Request) (full : Bool)
    (k : String) (previous : Option Json) : Run Json := do
  let recheck := do
    let hit := (← session.cache.get).documents[k]?
    if let some emit := session.cl.report then emit (FetchLog.lookup k hit.isSome)
    pure hit
  let pack ← if let some doc := previous then pure doc
    else match ← session.cl.packument req full (recheck := some recheck) with
    | .ok packet => do
      session.cache.modify fun c => {c with documents := c.documents.insert k packet.data}
      if let some emit := session.cl.report then emit (FetchLog.store k packet.data)
      log packet.notice
      pure packet.data
    | .error error => do
      -- As in the calculator, unavailable registry metadata means there
      -- is no known published replacement. Still test the installed node.
      log error.notice
      pure (.obj [("name",.str name),("versions",.obj [])])
  session.cache.modify fun c => {c with docs := c.docs.insert name pack}
  session.stop ("metavuln:packument:" ++ name)
  return pack

def document (s : Session) (name : String) : Document → Run Json
  | .memo pack => pure pack
  | .lookup req full k hit => loadDocument s name req full k hit

def cached (cl : Client) (id : String) : Run Json := do
  let .ok (_,row) ← DiskCache.get cl.cachePath id | return .obj []
  let some text := String.fromUTF8? row.data | throw (commandError cl.cfg "EINVALIDCACHE" "Invalid advisory data")
  value cl.cfg (Json.parse text)

/-- cacache receives a JS string for advisories. Its size field counts
    UTF-16 units, while the content digest always covers the UTF-8 bytes. -/
def storeText (root : System.FilePath) (key text : String) : IO Unit := do
  let h ← DiskCache.store root text.toUTF8
  DiskCache.insert root (Advisory.entry key text h.render (← DiskCache.clock))

def store (cl : Client) (key text : String) : IO Unit :=
  storeText cl.cachePath key text

/-- The source ID can be supplied by the server. Escape controls in the
    timing label only. Keep cache and graph identities byte-for-byte. -/
def labelKey (k : String) : String :=
  ((Json.str (redact k)).render.drop 1 |>.dropEnd 1).toString

def readRow (s : Session) (diskKey : String) : Run Json := do
  let row ← cached s.cl diskKey
  s.stop ("metavuln:cache:get:" ++ labelKey diskKey)
  return row

def compute (s : Session) (name : String) (source : Json) (parent : Option Advisory) : Run Advisory := do
  let k := key name source
  if let some a := (← s.cache.get).computed[k]? then return a
  let label := labelKey k
  s.start ("metavuln:calculate:" ++ label)
  let id := Binary.base64 (← digest .sha512 (Advisory.identity name source).toUTF8)
  let diskKey := Advisory.cacheKey name id
  s.start ("metavuln:cache:get:" ++ labelKey diskKey)
  let plan ← prepare s name
  -- Finish an in-memory lookup first. On a miss, read the local advisory
  -- before waiting for the registry. Both reads precede advisory.load.
  let (pack,row) ← if plan.waits then do
      let row ← readRow s diskKey
      pure (← document s name plan,row)
    else do
      let pack ← document s name plan
      pure (pack,← readRow s diskKey)
  s.start ("metavuln:load:" ++ label)
  let a ← value s.cl.cfg (Advisory.load name id source pack parent row)
  s.stop ("metavuln:load:" ++ label)
  if a.updated then
    s.start ("metavuln:cache:put:" ++ labelKey diskKey)
    let write ← (store s.cl diskKey a.json.render).toBaseIO
    s.stop ("metavuln:cache:put:" ++ labelKey diskKey)
    if let .error _ := write then
      log (Install.Command.warning s.cl.cfg "audit" "Unable to cache advisory data")
  s.cache.modify fun c => {c with computed := c.computed.insert k a}
  s.stop ("metavuln:calculate:" ++ label)
  return a

def enqueue (s : Session) (out : Array Advisory) (a : Advisory) : Run (Array Advisory) := do
  if (← s.cache.get).queued.contains a.id then return out
  s.cache.modify fun c => {c with queued := c.queued.insert a.id}
  return out.push a

def dependent (s : Session) (out : Array Advisory) (a : Advisory) (p : Parent) :
    Run (Array Advisory) := do
  let name := p.node.packageName
  if !s.groups.contains name then return out
  let child ← compute s name a.json (some a)
  let version := p.node.version
  let tested := child.remember version (some p.spec)
  let k := key name a.json
  s.cache.modify fun c => {c with computed := c.computed.insert k tested}
  if !tested.test version then return out
  enqueue s out tested

/-- Each extra non-empty frontier requires a newly affected location in
    the previous one. A final frontier can only add reasons to old nodes. -/
def walk (s : Session) (analysis : Analysis) (pending : Array Advisory) : Nat → Run Analysis
  | 0 => do
    if pending.isEmpty then return analysis
    throw (commandError s.cl.cfg "EAUDITLIMIT" "Audit exceeded the dependency graph size")
  | n+1 => do
    if pending.isEmpty then return analysis
    let mut state := analysis
    let mut next := #[]
    for a in pending do
      let opts := ReleasePolicy.options s.cl.cfg a.name s.now s.cl.platform.node
      let pack ← document s a.name (← prepare s a.name)
      let (step,parents) := state.scan s.scope.tree s.groups opts a pack
      state := step
      for p in parents do next ← dependent s next a p
    walk s state next n

def evaluate (cl : Client) (scope : Bulk.Scope) (entries : List (String × Json))
    (documents : Map Json := {}) (observer : Option AuditClient.Observer := none) : Run (Analysis × Map Json) := do
  if entries.isEmpty then return ({},documents)
  let s : Session := ⟨cl,scope,Bulk.index scope,← DiskCache.clock,← IO.mkRef {documents},observer⟩
  let mut pending := #[]
  for (name,src) in entries do
    pending ← enqueue s pending (← compute s name src none)
  let result ← walk s {} pending (scope.tree.order.length + 1)
  return (result.connect,(← s.cache.get).documents)

def analyze (cl : Client) (scope : Bulk.Scope) (entries : List (String × Json))
    (documents : Map Json := {}) (observer : Option AuditClient.Observer := none) : Run Analysis := do
  return (← evaluate cl scope entries documents observer).1

end Vnpm.Runtime.AuditGraph
