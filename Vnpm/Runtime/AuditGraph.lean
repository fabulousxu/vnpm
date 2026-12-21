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

def key (name : String) (src : Json) :=
  Advisory.cacheKey name (((src.get? "id").map Inspect.asString).getD "undefined")

def requested (groups : Bulk.Groups) (name : String) : Option Package.Spec.Request :=
  if groups.contains name && !name.isEmpty && (Package.Name.errors name).isEmpty then
    some ⟨name ++ "@*",some name,"*"⟩
  else none

def document (session : Session) (name : String) : Run Json := do
  if let some pack := (← session.cache.get).docs[name]? then return pack
  let some req := requested session.groups name |
    throw (commandError session.cl.cfg "EAUDIT" "Refusing a package outside the audit request")
  let full := (Registry.ReleasePolicy.cutoff session.cl.cfg 0).isSome
  let request := HttpClient.packumentRequest session.cl.cfg req full
  let k := (if full then "full:" else "corgi:") ++ request.url
  let previous := (← session.cache.get).documents[k]?
  let pack ← if let some doc := previous then pure doc else match ← session.cl.packument req full with
    | .ok packet => do
      session.cache.modify fun c => {c with documents := c.documents.insert k packet.data}
      log packet.notice
      pure packet.data
    | .error error => do
      -- As in the calculator, unavailable registry metadata means there
      -- is no known published replacement. Still test the installed node.
      log error.notice
      pure (.obj [("name",.str name),("versions",.obj [])])
  session.cache.modify fun c => {c with docs := c.docs.insert name pack}
  return pack

def cached (cl : Client) (id : String) : Run Json := do
  let .ok (_,row) ← DiskCache.get cl.cachePath id | return .obj []
  let some text := String.fromUTF8? row.data | throw (commandError cl.cfg "EINVALIDCACHE" "Invalid advisory data")
  value cl.cfg (Json.parse text)

/-- cacache receives a JS string for advisories. Its size field counts
    UTF-16 units, while the content digest always covers the UTF-8 bytes. -/
def store (cl : Client) (key text : String) : IO Unit := do
  let h ← DiskCache.store cl.cachePath text.toUTF8
  let time ← DiskCache.clock
  DiskCache.insert cl.cachePath {key,integrity := h.render,time,size := some (Utf16.length text)}

def compute (s : Session) (name : String) (source : Json) (parent : Option Advisory) : Run Advisory := do
  let k := key name source
  if let some a := (← s.cache.get).computed[k]? then return a
  let pack ← document s name
  let id := Binary.base64 (← digest .sha512 (Advisory.identity name source).toUTF8)
  let diskKey := Advisory.cacheKey name id
  let row ← cached s.cl diskKey
  let a ← value s.cl.cfg (Advisory.load name id source pack parent row)
  if a.updated then
    let write ← (store s.cl diskKey a.json.render).toBaseIO
    if let .error _ := write then
      log (Install.Command.warning s.cl.cfg "audit" "Unable to cache advisory data")
  s.cache.modify fun c => {c with computed := c.computed.insert k a}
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
      let pack ← document s a.name
      let (step,parents) := state.scan s.scope.tree s.groups opts a pack
      state := step
      for p in parents do next ← dependent s next a p
    walk s state next n

def evaluate (cl : Client) (scope : Bulk.Scope) (entries : List (String × Json))
    (documents : Map Json := {}) : Run (Analysis × Map Json) := do
  if entries.isEmpty then return ({},documents)
  let s : Session := ⟨cl,scope,Bulk.index scope,← DiskCache.clock,← IO.mkRef {documents}⟩
  let mut pending := #[]
  for (name,src) in entries do
    pending ← enqueue s pending (← compute s name src none)
  let result ← walk s {} pending (scope.tree.order.length + 1)
  return (result.connect,(← s.cache.get).documents)

def analyze (cl : Client) (scope : Bulk.Scope) (entries : List (String × Json))
    (documents : Map Json := {}) : Run Analysis := do
  return (← evaluate cl scope entries documents).1

end Vnpm.Runtime.AuditGraph
