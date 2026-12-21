import Vnpm.CLI.BuildLog
import Vnpm.Runtime.Review
import Vnpm.Runtime.Script
import Vnpm.Install.Retention

namespace Vnpm.Runtime.BuildScripts

open CLI Config Graph Lifecycle Lifecycle.Build

def preflight (cfg : Layers) (tree : Tree) (opts : Lifecycle.Review.Options)
    (oneOff := false) : IO (Option Result) := do
  if !cfg.flag "strict-allow-scripts" then return none
  return BuildLog.strict cfg (← Review.collect tree opts) oneOff

def hydrate (n : Node) (path : String) (ancient : Bool) : IO Node := do
  let mut scripts := n.pkg.get "scripts"
  let has := (events true).any (fun ev => Package.Update.truthy (scripts.get ev))
  if !has && (ancient || Lockfile.Rebuild.script n.pkg) then
    let (disk,_) ← Actual.readManifest path
    scripts := disk.get "scripts"
  let pkg := n.pkg.set "scripts" scripts
  if Lifecycle.Review.considerGyp pkg && (← Review.binding path) then
    scripts := scripts.set "install" (.str "node-gyp rebuild")
  return {n with pkg := n.pkg.set "scripts" scripts}

def items (tree : Tree) (nodes : List Node) (o : Settings) (ancient := false) : IO (List Item) := do
  let idx := ScriptIdentity.linkIndex tree
  let mut items := []
  for node in nodes do
    let target := (tree.node? node.target).getD node
    let target ← if o.ignore && !o.bins then pure target else hydrate target node.path ancient
    items := item tree idx o node target :: items
  return items.reverse

/-- Keep structured failure information until the caller has observed the
    result. Only failed background commands carry captured output. -/
structure Execution where
  failure : Option Script.Failure := none
  captured : Option (String × String) := none

def Execution.lines (e : Execution) : List String :=
  match e.captured with
  | some (out,err) => [out,err].filter (!·.isEmpty)
  | none => []

def Execution.result (e : Execution) (cfg : Layers) : Option Result :=
  e.failure.map fun failure =>
    match failure with
    | .status dir shell cmd code => ScriptLog.failure cfg dir shell cmd code e.lines
    | .signal dir shell cmd sig => ScriptLog.signalFailure cfg dir shell cmd sig e.lines
    | other => other.result cfg

def internal (e : Result) : Execution := {failure := some (.internal e)}

def captured (cfg : Layers) (inv : Invocation) (r : Posix.Output) : Execution := Id.run do
  let shell := Script.shellName cfg
  let failure : Script.Failure ← match r.status with
    | .exited 0 => return {}
    | .exited code => pure (.status inv.dir shell inv.command code.toUInt32)
    | .signaled n => pure (.signal inv.dir shell inv.command (Lifecycle.Process.signalName n))
    | .failed 2 => pure (.missing inv.dir shell)
    | .failed errno => return internal (commandError cfg "ESPAWN" s!"spawn {shell}: errno {errno}")
  let trim := fun bytes => SemVer.trim (Utf8.decode bytes)
  return {failure := some failure, captured := some (trim r.stdout,trim r.stderr)}

def executeHook (loaded : Loaded) (state : Script.Session) (n : Node) (event : String) (cmd : Json)
    (extra : Environment := []) : IO Execution := do
  let cfg := loaded.config
  if cfg.flag "foreground-scripts" then
    match ← Script.invoke loaded state n.path n.pkg event cmd [] extra with
    | .ok _ => return {}
    | .error e => return {failure := some e}
  let .str script := cmd | return internal (commandError cfg "" "cmd.trim is not a function")
  let base ← match ← Script.environment loaded state with
    | .ok env => pure env
    | .error e => return internal e
  let inv : Invocation := {dir := n.path,pkg := n.pkg,event,script,extra}
  let env := inv.env loaded.ctx.appRoot base
  return captured cfg inv (← Posix.capture inv.dir (Script.shellName cfg) ["-c",inv.command] env)

def invoke (loaded : Loaded) (state : Script.Session) (n : Node) (event : String) (cmd : Json)
    (extra : Environment := []) : IO (Option Result) := do
  return (← executeHook loaded state n event cmd extra).result loaded.config

def run (loaded : Loaded) (state : Script.Session) (h : Hook) (isolated := false) : IO Execution := do
  let extra := Build.env h.item ((loaded.ctx.env.lookup "NODE_PATH").getD "") isolated
  executeHook loaded state h.item.target h.event h.script extra

structure Observer where
  start : String → IO Unit := fun _ => pure ()
  stop : String → IO Unit := fun _ => pure ()
  strict : String → IO Unit := fun _ => pure ()
  launching : Hook → IO Unit := fun _ => pure ()
  completed : Hook → Execution → IO Unit := fun _ _ => pure ()
  dropped : Tree → Node → String → Locations → Locations → IO Unit := fun _ _ _ _ _ => pure ()
  rejected : Node → String → Json → Execution → Bool → IO Unit := fun _ _ _ _ _ => pure ()

structure Builder where
  observer : Observer := {}
  loaded : Loaded
  session : Script.Session
  tree : Tree
  optional : Bool := false
  isolated : Bool := false
  failed : IO.Ref Locations
  linkBins : List Node → IO Unit

def terminated (cfg : Layers) (session : Script.Session) : IO (Option Result) := do
  if let some signal := session.delayed then
    if let some n ← signal.get then
      return some (BuildLog.terminated cfg (Lifecycle.Process.signalName n))
  return none

inductive Disposition where
  | abort (err : Result) (interrupted : Bool)
  | omitBranch (drop : Locations)

/-- Required failures keep the actual child error. A pending foreground
    signal also aborts a build that could have dropped the whole branch. -/
def disposition (tree : Tree) (prior : Locations) (loc : String) (optional : Bool)
    (error : Result) (termination : Option Result) : Disposition :=
  match if optional then Install.Retention.dropOnError tree prior loc else none with
  | none => .abort error false
  | some drop =>
    match termination with
    | some failure => .abort failure true
    | none => .omitBranch drop

def check (b : Builder) (h : Hook) (result : Execution) : IO (Option Result) := do
  let some error := result.result b.loaded.config | return none
  let loc := if b.isolated then h.item.target.location else h.item.node.location
  let signal ← terminated b.loaded.config b.session
  let prior ← b.failed.get
  match disposition b.tree prior loc b.optional error signal with
  | .abort failure interrupted =>
    b.observer.rejected h.item.target h.event h.script result interrupted
    return some failure
  | .omitBranch drop =>
    b.failed.set drop
    b.observer.dropped b.tree h.item.node loc prior drop
    return none

def phase (h : Hook) := "build:run:" ++ h.event
/-- The JS proxy has no location field at the root. Other non-link
    subjects use the physical location, not the logical policy key. -/
def location (h : Hook) :=
  if h.item.node.isRoot then "undefined"
  else if h.item.node.isLink then h.item.target.location else h.item.node.location

def timer (h : Hook) := phase h ++ ":" ++ location h

def launch (b : Builder) (h : Hook) : IO Unit := do
  b.observer.start (timer h)
  b.observer.launching h

def finished (b : Builder) (h : Hook) (outcome : Execution) : IO (Option Result) := do
  b.observer.completed h outcome
  let pending ← check b h outcome
  if pending.isNone then b.observer.stop (timer h)
  return pending

private abbrev Job := Task (Except IO.Error (Hook × Execution))

/-- Only child execution runs concurrently. Commit failures in the parent
    and drain every started job before crossing a phase or moving any files. -/
def parallel (b : Builder) (hooks : List Hook) (limit : Nat) : IO (Option Result) := do
  let mut waiting := hooks
  let mut jobs : List Job := []
  let mut first : Option Result := none
  for _ in [:hooks.length] do
    for _ in [:hooks.length] do
      if first.isSome || jobs.length >= max 1 limit then break
      let h :: tail := waiting | break
      waiting := tail
      let failed ← b.failed.get
      if failed.contains h.item.target.location || failed.contains h.item.node.location then continue
      launch b h
      let task ← IO.asTask (prio := .dedicated) do
        return (h, ← run b.loaded b.session h b.isolated)
      jobs := task :: jobs
    let job :: rest := jobs | break
    let (finished,pending) ← IO.waitAny' (job :: rest)
    jobs := pending
    let outcome ← match finished with
      | .error e => pure (some (commandError b.loaded.config "ESPAWN" e.toString))
      | .ok (h,result) => BuildScripts.finished b h result
    if first.isNone then first := outcome
  return first

def stages (b : Builder) (waves : List (List Hook)) : IO (Option Result) := do
  for wave in waves do
    let first :: _ := wave | continue
    b.observer.start (phase first)
    if !b.loaded.config.flag "foreground-scripts" && wave.length > 1 then
      if let .error err ← Script.environment b.loaded b.session then return some err
      let cpus := ((← b.session.base.get).map Prod.snd).getD 1
      if let some e ← parallel b wave (max 1 (cpus - 1)) then return some e
    else
      for h in wave do
        let failed ← b.failed.get
        if failed.contains h.item.target.location || failed.contains h.item.node.location then continue
        launch b h
        if let some err ← finished b h (← run b.loaded b.session h b.isolated) then return some err
    b.observer.stop (phase first)
  return none

def perform (b : Builder) (plan : Batch) : IO (Option Result) := do
  if let some e ← stages b plan.before then return some e
  let failed ← b.failed.get
  let bins := plan.bins.filter (fun n => !failed.contains n.location && !failed.contains n.target)
  if !bins.isEmpty then
    -- A shared conflict-free dispatch owns the destinations. Track the
    -- participating packages over that batch, including their wait.
    let labels := (bins.filter (fun n => Package.Update.truthy (n.pkg.get "bin"))).map
      (fun n => "build:link:" ++ n.location)
    if !labels.isEmpty then b.observer.start "build:link"
    for label in labels do b.observer.start label
    b.linkBins bins
    for label in labels do b.observer.stop label
    if !labels.isEmpty then b.observer.stop "build:link"
  stages b plan.after

def review (b : Builder) (o : Settings) (items : List Item) (links : Bool) :
    IO (Option Result) := do
  let some e := BuildLog.late b.loaded.config o items links | return none
  b.observer.strict (BuildLog.lateText (items.filter (unreviewed o links)) links)
  return some e

def executeParts (b : Builder) (o : Settings) (deps links : List Item) : IO (Option Result) := do
  let obs := b.observer
  obs.start "build"
  -- Both strict checks must complete before the first dependency hook.
  if let some e ← review b o links true then return some e
  obs.start "build:deps"
  obs.start "build:queue"
  if let some e ← review b o deps false then return some e
  let plan := batch o deps false
  obs.stop "build:queue"
  if let some e ← perform b plan then return some e
  obs.stop "build:deps"
  if !links.isEmpty then
    obs.start "build:links"
    obs.start "build:queue"
    let linked := batch o links true
    obs.stop "build:queue"
    if let some e ← perform b linked then return some e
    obs.stop "build:links"
  obs.stop "build"
  return none

def executeItems (b : Builder) (o : Settings) (xs : List Item) : IO (Option Result) := do
  let (deps,links) := Build.split b.tree xs
  executeParts b o deps links

def execute (b : Builder) (o : Settings) (nodes : List Node) (ancient := false) : IO (Option Result) := do
  if o.ignore && !o.bins then return none
  executeItems b o (← items b.tree nodes o ancient)

end Vnpm.Runtime.BuildScripts
