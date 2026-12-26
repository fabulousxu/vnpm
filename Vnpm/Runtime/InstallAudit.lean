import Vnpm.Install.QuickAudit
import Vnpm.Runtime.AuditGraph

namespace Vnpm.Runtime.InstallAudit

open Config Vnpm.Audit RegistryAPI CLI

abbrev Check := Option (Except Result Report)

abbrev Output := Check × String

/-- The parent owns this slot. A pending continuation closes over a real
    worker and consumes its result at most once, including on rollback. -/
inductive Slot (α : Type) where
  | idle
  | pending (job : IO α)
  | joining
  | finished (answer : α)
  | failed (error : IO.Error)

def Slot.claim (s : Slot α) : Option (IO α) × Slot α :=
  match s with
  | .pending task => (some task,.joining)
  | _ => (none,s)

def Slot.result : Slot α → Option α
  | .finished answer => some answer
  | _ => none

def Slot.complete : Except IO.Error α → Slot α
  | .ok value => .finished value
  | .error err => .failed err

abbrev Queue := IO.Ref (Slot Output)

abbrev Decoder := Bulk.Scope → Json → Except Graph.Error Json.Fields

structure Options where
  target : Option Json := none
  observer : Option AuditClient.Observer := none
  pending : Option Queue := none
  enabled : Bool := true
  analyzed : Analysis → IO Unit := fun _ => pure ()
  verify : Option Decoder := none

/-- The only writer is the parent installation. Stop waiting and retain
    the failure if processing a completed request itself raises. -/
def Options.join (opts : Options) : IO (Option Output) := do
  let some ref := opts.pending | return none
  let (task, state) := (← ref.get).claim
  if let some run := task then
    ref.set state
    let answer ← run.toBaseIO
    ref.set (Slot.complete answer)
  let current ← ref.get
  match current with
  | .joining => throw (IO.userError "Recursive audit wait")
  | .failed error => throw error
  | _ => return current.result

/-- Join even when reification throws or returns a structured failure. -/
def Options.withJoin (o : Options) (action : IO α) : IO α := do
  try action finally discard o.join

/-- A caller with a structural check must wait for the report before
    publishing. A transport failure has no report to validate. -/
def rejection (pending : Option Output) (immediate : Check) : Option Result :=
  match (pending.map Prod.fst).getD immediate with
  | some (.error err) => some err
  | _ => none

def Options.blocked (opts : Options) (immediate : Check) : IO (Option Result) := do
  if opts.verify.isNone then return none
  return rejection (← opts.join) immediate

structure Input where
  client : HttpClient.Client
  registry : Layers
  scope : Bulk.Scope
  fix : Bool
  documents : Graph.Map Json

def input (cl : HttpClient.Client) (tree : Graph.Tree) (names : List String)
    (fix : Bool) (documents : Graph.Map Json) (opts : Options) : Except Result Input := do
  let mapError := graphError cl.cfg cl.command tree.opts.root
  let scope ← (Install.QuickAudit.scope tree names cl.cfg).mapError mapError
  let registry ← (AuditClient.endpoint cl.cfg opts.target).mapError mapError
  return ⟨cl,registry,scope,fix,documents⟩

def analyze (i : Input) (answer : AuditClient.Answer) (notice : String)
    (opts : Options) : Run (Option Report) := do
  let cfg := i.client.cfg
  log notice
  let selected := Diagnostic.select (i.fix && opts.verify.isNone) answer
  match ← take (selected.mapError (AuditClient.error cfg)) with
  | none => return none
  | some body =>
    let entries ← match opts.verify with
      | none => value cfg (Bulk.advisories body)
      | some decode =>
        match decode i.scope body with
        | .error e => throw {exitCode := 1,errorCode := e.code,stderr := e.message}
        | .ok fields => pure fields
    let analysis ← AuditGraph.analyze i.client i.scope entries i.documents opts.observer
    opts.analyzed analysis
    return some (analysis.report i.scope.tree)

def receive (i : Input) (opts : Options) (answer : AuditClient.Answer × String) (init : Bool) :
    IO Output := do
  let (result,output) ← (analyze i answer.1 answer.2 opts).run.run {}
  if init then
    if let some obs := opts.observer then obs.stop "auditReport:init"
  match result with
  | .error e => return (some (.error e),output.errors)
  | .ok report => return (report.map Except.ok,output.errors)

/-- A direct caller can start the inventory POST while preparing files.
    The worker never touches a listener, transaction or shared notice set.
    Its network events are delivered by the owner in original order. -/
def submit (node : String) (i : Input) (opts : Options) : IO Bool := do
  let some queue := opts.pending | return false
  let some obs := opts.observer | return false
  let p := AuditClient.preview (i.registry.flag "offline") i.scope
  unless AuditClient.submitted p do return false
  let .idle ← queue.get | throw (IO.userError "Duplicate quick audit")
  obs.begin p
  let task ← IO.asTask (prio := .dedicated) do
    let events ← IO.mkRef (#[] : Array Registry.FetchLog.Event)
    let buffered := i.client.report.map (fun _ e => events.modify (·.push e))
    let client := {i.client with cfg := i.registry, report := buffered, notices := ← IO.mkRef {}}
    let answer ← AuditClient.query node client i.scope
    return (answer, ← events.get)
  queue.set (.pending do
    let (result,events) ← match ← IO.wait task with
      | .ok data => pure data
      | .error err => throw err
    if let some notify := i.client.report then
      for e in events do notify e
    let init ← obs.received p result.1
    let answer ← receive i opts result init
    obs.stop "reify:audit"
    return answer)
  return true

/-- None means that the observer owns a live request and must join it.
    Ordinary npm callers and empty or disabled lookups always return now. -/
def run (node : String) (cl : HttpClient.Client) (tree : Graph.Tree) (names : List String)
    (fix : Bool) (documents : Graph.Map Json) (opts : Options := {})
    (priorNames : List String := []) : IO (Option Output) := do
  let i ← match input cl tree names fix documents opts with
    | .error e => return some (some (.error e),"")
    | .ok ready => pure ready
  let i := {i with scope.priorNames := priorNames}
  if ← submit node i opts then return none
  let (result,init) ← AuditClient.observed node {cl with cfg := i.registry} i.scope opts.observer
  return some (← receive i opts result init)

end Vnpm.Runtime.InstallAudit
