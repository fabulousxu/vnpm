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

def background (cfg : Layers) (inv : Invocation) (env : Environment) : IO (Option Result) := do
  let shell := Script.shellName cfg
  let r ← Posix.capture inv.dir shell ["-c",inv.command] env
  if r.status == .exited 0 then return none
  let output := [r.stdout,r.stderr].map fun bytes => SemVer.trim (Utf8.decode bytes)
  let lines := output.filter (!·.isEmpty)
  return some <| match r.status with
    | .exited code => ScriptLog.failure cfg inv.dir shell inv.command code.toUInt32 lines
    | .signaled n => ScriptLog.signalFailure cfg inv.dir shell inv.command (Lifecycle.Process.signalName n) lines
    | .failed 2 => ScriptLog.missing cfg inv.dir shell
    | .failed errno => commandError cfg "ESPAWN" s!"spawn {shell}: errno {errno}"

def invoke (loaded : Loaded) (state : Script.Session) (n : Node) (event : String) (cmd : Json)
    (extra : Environment := []) : IO (Option Result) := do
  let cfg := loaded.config
  if cfg.flag "foreground-scripts" then
    match ← Script.run loaded state n.path n.pkg event cmd [] extra with
    | .ok _ => return none
    | .error e => return some e
  let .str script := cmd | return some (commandError cfg "" "cmd.trim is not a function")
  let base ← match ← Script.environment loaded state with
    | .ok env => pure env
    | .error e => return some e
  let inv : Invocation := {dir := n.path,pkg := n.pkg,event,script,extra}
  background cfg inv (inv.env loaded.ctx.appRoot base)

def run (loaded : Loaded) (state : Script.Session) (h : Hook) (isolated := false) : IO (Option Result) := do
  let extra := Build.env h.item ((loaded.ctx.env.lookup "NODE_PATH").getD "") isolated
  invoke loaded state h.item.target h.event h.script extra

structure Observer where
  start : String → IO Unit := fun _ => pure ()
  stop : String → IO Unit := fun _ => pure ()
  strict : String → IO Unit := fun _ => pure ()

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

def check (b : Builder) (h : Hook) (error : Option Result) : IO (Option Result) := do
  if error.isSome && b.optional then
    let loc := if b.isolated then h.item.target.location else h.item.node.location
    if let some failed := Install.Retention.dropOnError b.tree (← b.failed.get) loc then
      if let some failure ← terminated b.loaded.config b.session then return some failure
      b.failed.set failed
      return none
  return error

private abbrev Job := Task (Except IO.Error (Hook × Option Result))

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
      let task ← IO.asTask (prio := .dedicated) do
        return (h, ← run b.loaded b.session h b.isolated)
      jobs := task :: jobs
    let job :: rest := jobs | break
    let (finished,pending) ← IO.waitAny' (job :: rest)
    jobs := pending
    let outcome ← match finished with
      | .error e => pure (some (commandError b.loaded.config "ESPAWN" e.toString))
      | .ok (h,error) => check b h error
    if first.isNone then first := outcome
  return first

def stages (b : Builder) (waves : List (List Hook)) : IO (Option Result) := do
  for wave in waves do
    if wave.isEmpty then continue
    if !b.loaded.config.flag "foreground-scripts" && wave.length > 1 then
      if let .error err ← Script.environment b.loaded b.session then return some err
      let cpus := ((← b.session.base.get).map Prod.snd).getD 1
      if let some e ← parallel b wave (max 1 (cpus - 1)) then return some e
    else
      for h in wave do
        let failed ← b.failed.get
        if failed.contains h.item.target.location || failed.contains h.item.node.location then continue
        if let some err ← check b h (← run b.loaded b.session h b.isolated) then return some err
  return none

def perform (b : Builder) (plan : Batch) : IO (Option Result) := do
  if let some e ← stages b plan.before then return some e
  let failed ← b.failed.get
  let bins := plan.bins.filter (fun n => !failed.contains n.location && !failed.contains n.target)
  if !bins.isEmpty then b.linkBins bins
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
