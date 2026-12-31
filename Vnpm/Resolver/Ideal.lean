import Vnpm.Resolver.Progress
import Vnpm.Resolver.Verify
import Vnpm.Resolver.Peers

namespace Vnpm.Resolver.Ideal

open Graph

inductive Error where
  | graph (reason : Graph.Error)
  | peer (detail : Candidate.Conflict)
  | placement (detail : Place.Conflict)
  | package (failure : Failure)
  | invalid (request : Verify.Request)
  deriving Repr

def Error.reason : Error → Graph.Error
  | .graph e => e
  | .peer _ => ⟨"ERESOLVE", "unable to resolve dependency tree"⟩
  | .placement _ => ⟨"ERESOLVE", "could not resolve"⟩
  | .package f => f.error
  | .invalid r => ⟨"EINVALIDTREE", "Unresolved dependency " ++ r.dependency.name ++ " from " ++ r.owner.location⟩

structure Work where
  tree : Tree
  pending : List String := []
  pathKeys : PathKeys := {}
  seen : Locations := {}
  links : List String := []
  conflicts : List EdgeId := []
  warnings : List Place.Conflict := []
  failures : List String := []
  changed : Bool := false
  groups : Map Candidate.Group := {}
  /-- Peer requests that would have lost their provider during replacement. -/
  rechecks : List (EdgeId × String) := []
  /-- Replacements that would have removed a required user's provider.
      Reconsider those slots once all users have been processed. -/
  deferred : Locations := {}
  preload : List Candidate.Request := []

/-- Diagnostics accumulated before an error must reach the caller even
    though no verified tree was produced. -/
structure Rejection where
  error : Error
  warnings : List Place.Conflict := []

def Work.reject (w : Work) (error : Error) : Rejection := ⟨error, w.warnings⟩

structure Result where
  checked : Verify.Checked
  warnings : List Place.Conflict
  engineWarnings : List Node
  changed : Bool

def Result.tree (r : Result) := r.checked.scope.tree
def Result.inert (r : Result) := r.checked.scope.inert

def Work.enqueue (w : Work) (loc : String) (force := false) : Work :=
  let seen := if force then w.seen.erase loc else w.seen
  let pending := if seen.contains loc || w.pending.contains loc then w.pending else loc :: w.pending
  {w with pending, seen}

def Work.resolveLinks (w : Work) (follow : Bool) : Work := Id.run do
  let mut next := {w with links := []}
  for loc in w.links do
    let some link := w.tree.node? loc | continue
    let some target := link.link.bind w.tree.node? | continue
    if follow || target.search.contains "" then
      next := next.enqueue target.location
  return next

def Work.next? (w : Work) (follow : Bool) : Option (Node × Work) := do
  let usable := fun (work : Work) => (work.pending.filter (!work.seen.contains ·)).filterMap work.tree.node?
  let first := usable w
  let w := if first.isEmpty then w.resolveLinks follow else w
  let nodes := if first.isEmpty then usable w else first
  let sorted := orderCached w.tree nodes w.pathKeys
  let n :: rest := sorted.1 | none
  return (n, {w with
    pending := rest.map (·.location)
    pathKeys := sorted.2
    seen := w.seen.insert n.location})

def seeds (targets : List String) := ("" :: targets).eraseDups

/-- #initTree scans only the ordinary dependency closure. -/
def needsVisit (t : Tree) (settings : Settings) (loc : String) : Bool :=
  (t.edgesOut loc).any fun e =>
    !settings.ignoreOptionalPeer e && (e.dest.isNone || e.problem.isSome)

/-- #queueNamedUpdates selects installed nodes across the inventory.
    A dependency bundled by the project itself is not in a dep bundle. -/
def namedTarget (t : Tree) (settings : Settings) (n : Node) : Bool :=
  !t.opts.global && !settings.targets.isEmpty &&
    settings.placement.updateNames.contains n.name && !n.isTop &&
    !(Bundle.bundler t n.location).any (!·.isEmpty)

/-- A named update or repair needs each incoming edge's source even
    behind a workspace link. Audit repair skips all bundled nodes. -/
def requestedVisit (t : Tree) (settings : Settings) (loc : String) : Bool :=
  (t.edgesOut loc).any fun e =>
    settings.requestedEdge e || (e.dest.bind t.node?).any fun n =>
      namedTarget t settings n ||
      (settings.vulnerable n && (Bundle.bundler t n.location).isNone)

def initialQueue (t : Tree) (settings : Settings) (reached : Locations) (prior : Tree := t) :
    List String :=
  let base := seeds settings.targets
  let requested := (.ofList base : Locations)
  let retry := (t.all.map Node.location).filter fun loc =>
    !requested.contains loc &&
      ((reached.contains loc && needsVisit prior settings loc) || requestedVisit t settings loc)
  retry.eraseDups.reverse ++ base

/-- Scan the original closure before editing the project declarations.
    An owner can lose its last incoming edge while still being installed.
    The current inventory and requests decide what we can actually visit. -/
def initial (t : Tree) (settings : Settings) (prior : Tree := t) : Except Graph.Error Work := do
  -- #initTree follows edge.to only. A link has no dependency edges of
  -- its own. Queue its target with the other links in #resolveLinks,
  -- after ordinary requests, unless the target was explicitly selected.
  let reached ← dependencySet prior [""] (fun _ => true)
  return {tree := t, pending := initialQueue t settings reached prior,
          conflicts := settings.placement.conflicts, changed := settings.requested}

/-- A newly placed package may adopt an existing package whose own
    declarations were outside the initial root closure. Visit it only for
    a missing or invalid edge, after ordinary placement and link handling.
    A refresh request for an otherwise valid dependency is not a repair. -/
def inheritedProblem (w : Work) (s : Settings) (failures : Locations) (n : Node) : Bool :=
  !w.seen.contains n.location && (s.follow || n.search.contains "") &&
    (w.tree.edgesOut n.location).any fun e =>
      e.problem.isSome && !w.conflicts.contains (idOf e) && problem w.tree s failures e

def Work.nextStep (w : Work) (s : Settings) : Except Graph.Error (Option (Node × Work)) := do
  if let some next := w.next? s.follow then return some next
  if !s.loaded || !w.changed then return none
  let candidates := w.tree.all.filter (inheritedProblem w s (.ofList w.failures))
  if candidates.isEmpty then return none
  let live ← Walk.reachable w.tree [""] fun e =>
    e.problem.isNone && e.kind != .peerOptional
  let pending := (candidates.map Node.location).filter live.contains
  return ({w with pending, links := []} : Work).next? s.follow

/-- A changed destination must invalidate a prior visit when replacing a node
    or when the current request writes or explicitly mutates the tree. -/
def recheckSource (replace save requested : Bool) := replace || save || requested

/-- Upstream queues refer to live nodes. Follow retained children to their
    new paths and invalidate candidate groups rooted at the old paths. -/
def Work.transfer (w : Work) (m : Mutation.Move) : Work :=
  {w with pending := w.pending.map m.location
          links := w.links.map m.location
          rechecks := w.rechecks.map fun ((src, name), dest) => ((m.location src, name), m.location dest)
          deferred := .ofList (w.deferred.toList.map m.location)
          failures := w.failures.map m.location
          seen := .ofList (w.seen.toList.map m.location)
          groups := w.groups.filter (fun loc _ => loc != m.before && m.location loc == loc)}

/-- When a newly placed node still needs a dependency below its own
    slot, pruneForReplacement temporarily detaches the node. Keep the
    required node for final verification, but record its satisfied peer
    consumers so their independent placement checks still run. -/
def revisitedPeers (t : Tree) (loc : String) (replaced : Bool) (request : Edge) :
    List (EdgeId × String) :=
  if replaced && (t.edgesOut loc).any (fun e => e.dest == some loc && e.problem.isSome) then
    let others := (t.edgesIn loc).filter fun e =>
      e.src != loc && e.src != request.src && e.kind == .peer && e.problem.isNone
    others.map fun e => (idOf e, loc)
  else []

def Work.track (w : Work) (s : Settings) (p : Place.Placement) : Work := Id.run do
  let w := (p.move.map w.transfer).getD w
  let some n := p.installed? | return w
  let some live := w.tree.node? n.location | return w
  let failures := if live.error.isSome then w.failures ++ [n.location] else w.failures
  let deferred := if p.deferred then w.deferred.insert n.location else w.deferred.erase n.location
  let mut w := {w with changed := true, failures, deferred}
  let replace := p.selected.any (·.decision.self == .replace)
  let checks := revisitedPeers w.tree n.location replace p.edge
  w := {w with rechecks := checks ++ w.rechecks.filter (·.2 != n.location)}
  for e in w.tree.edgesIn n.location do
    if idOf e == idOf p.edge || e.problem.isNone || w.conflicts.contains (idOf e) then continue
    w := w.enqueue e.src (recheckSource replace s.save s.requested)
  w := w.enqueue live.location true
  for n in p.needEvaluation do w := w.enqueue n.location true
  let env : Candidate.Environment := {tree := w.tree, settings := s}
  let group : Candidate.Group := {tree := w.tree, source := live}
  let preload := (problems w.tree s (.ofList w.failures) w.conflicts live.location).filterMap fun e => do
    let q ← (Candidate.request env group live e).toOption
    return {q with link := false}
  w := {w with preload := w.preload ++ preload}
  return w

def owner (tree : Tree) (loc : String) : String := Id.run do
  let some n := tree.node? loc | return loc
  let id := n.pkg.text "_id"
  if !id.isEmpty then return id
  if !n.packageName.isEmpty && !n.version.isEmpty then return n.packageName ++ "@" ++ n.version
  return loc

def placement (tree : Tree) (p : Place.Placement) : Option Progress.Placement :=
  p.selected.map fun trial =>
    ⟨trial.decision.target, p.dep.name, p.dep.version, trial.decision.result.label,
      owner tree p.edge.src, p.edge.spec⟩

namespace Shadow

/-- A hoisted version can be hidden by a *newer* installed copy which does
    not satisfy the request. Ordinary dedupe deliberately prefers the newer
    version. Only reconsider an invalid required edge after placement. -/
def candidate? (tree : Tree) (edge : Edge) : Option (Node × Node) := do
  guard (edge.problem == some .invalid && (edge.kind == .prod || edge.kind == .dev))
  let child ← edge.dest.bind tree.node?
  guard (!child.isLink && !child.workspace && (Bundle.bundler tree child.location).isNone)
  let parent ← child.parent.bind tree.node?
  let grand ← parent.resolveParent
  let replacement ← resolve? tree grand child.name
  guard (compareVersions replacement child == some .lt && replacement.error.isNone &&
    satisfies tree replacement edge)
  return (child, replacement)

def restored (tree : Tree) (e : Edge) (loc : String) : Bool :=
  (edge? tree e.src e.name).any fun live =>
    live.toDependency == e.toDependency && live.problem.isNone && live.dest == some loc

/-- Check the actual rewired graph, including every remaining consumer.
    Reject a speculative removal if a link would lose its target. -/
def acceptable (before after : Tree) (edge : Edge) (child replacement : String) : Bool :=
  restored after edge replacement &&
  (before.edgesIn child).all (fun e =>
    !after.nodes.contains e.src || restored after e replacement) &&
  before.all.all (fun n => !after.nodes.contains n.location ||
    n.link.all (fun loc => !before.nodes.contains loc || after.nodes.contains loc))

def repair (tree : Tree) (src name : String) : Except Graph.Error Tree := do
  let some e := edge? tree src name | return tree
  let some (child, replacement) := candidate? tree e | return tree
  unless ← canReplace tree child replacement do return tree
  let next ← Mutation.remove tree (.ofList [child.location])
  return if acceptable tree next e child.location replacement.location then next else tree

end Shadow

def Work.place (w : Work) (s : Settings) (task : Candidate.Proposal) (edge : Edge) :
    Except Error Place.Result := do
  let origins := task.reusableGroup.map fun g => Candidate.sources w.tree g.source g.parents
  let opts := {s.placement with conflicts := w.conflicts, legacy := w.tree.opts.legacyPeerDeps, origins}
  let policy : Policy := {
    explicitRequest := s.requestedEdge edge, preferDedupe := s.preferDedupe, vulnerable := s.vulnerable }
  let ctx : Context := {tree := w.tree, proposed := task.group.tree, entry := edge, policy}
  (Place.run ctx task.dep opts).mapError fun
    | .graph e => Error.graph e
    | .peer c => Error.placement c

def Work.commit (w : Work) (s : Settings) (task : Candidate.Proposal) :
    Except Error (Work × List Place.Placement) := do
  let some edge := edge? w.tree task.edge.src task.edge.name | return (w, [])
  let result ← w.place s task edge
  let tree ← (Shadow.repair result.tree edge.src edge.name).mapError Error.graph
  let next := {w with tree, conflicts := result.conflicts, warnings := w.warnings ++ result.warnings}
  return (result.placements.foldl (fun acc p => acc.track s p) next, result.placements)

def propose {m : Type → Type} [Monad m] (env : Candidate.Environment) (provider : Candidate.Provider m)
    (w : Work) (n : Node) (e : Edge) (group : Option Candidate.Group) (limit : Nat)
    (fresh : Candidate.Seed env n) : ExceptT Rejection m Candidate.Proposal := do
  let proposed ← (Candidate.propose env provider n e group limit fresh).run
  ExceptT.mk (pure (proposed.mapError fun
    | .graph e => w.reject (.graph e)
    | .conflict detail => w.reject (.peer detail)))

def Work.peerDecision (w : Work) (probe : Except Error Place.Result) : Except Rejection Work := do
  let result ← probe.mapError w.reject
  return {w with warnings := w.warnings ++ result.warnings}

/-- Probe the peer without its temporarily detached provider. Only
    diagnostics cross this boundary. A successful probe must not replace
    the user's requested alias with a different package of the same name. -/
def Work.checkPeer {m : Type → Type} [Monad m] (w : Work) (env : Candidate.Environment)
    (provider : Candidate.Provider m) (src name dest : String) (limit : Nat) :
    ExceptT Rejection m Work := do
  let some old := edge? w.tree src name | return w
  if old.dest != some dest || old.kind != .peer || old.problem.isSome ||
      w.conflicts.contains (idOf old) then return w
  let tree ← ExceptT.mk (pure ((Mutation.remove w.tree (.ofList [dest])).mapError (w.reject ∘ Error.graph)))
  let some node := tree.node? src | return w
  let some edge := edge? tree src name | return w
  if edge.problem.isNone then return w
  let env := {env with tree}
  let task ← propose env provider w node edge none limit (Candidate.seed env node)
  let shadow := {w with tree}
  ExceptT.mk (pure (w.peerDecision (shadow.place env.settings task edge)))

def step {m : Type → Type} [Monad m] (env : Candidate.Environment) (provider : Candidate.Provider m)
    (w : Work) (n : Node) (peerLimit : Nat)
    (prefetch : List Candidate.Request → m Unit) (notify : Progress.Observer m) : ExceptT Rejection m Work := do
  let s := env.settings
  let mut w := w
  if !w.rechecks.isEmpty then
    let (checks, rest) := w.rechecks.partition (·.1.1 == n.location)
    w := {w with rechecks := rest}
    for ((src, name), dest) in checks do
      w ← w.checkPeer env provider src name dest peerLimit
  let env := {env with tree := w.tree}
  let fresh := Candidate.seed env n
  let mut groups := w.groups
  let mut tasks := []
  for e in problems w.tree s (.ofList w.failures) w.conflicts n.location do
    let group := groups[n.location]?
    let task ← propose env provider w n e group peerLimit fresh
    if let some g := task.reusableGroup then groups := groups.insert n.location g
    tasks := task :: tasks
  let mut next := {w with groups}
  for task in Collate.sortBy tasks.reverse (·.edge.name) do
    let (current, placements) ← ExceptT.mk (pure ((next.commit s task).mapError next.reject))
    for p in placements do
      if let some item := placement current.tree p then liftM (notify (.placed item))
    next := current
  let links := (next.tree.edgesOut n.location).filterMap fun e => do
    let child ← e.dest.bind next.tree.node?
    guard child.isLink
    return child.location
  if !next.preload.isEmpty then liftM (prefetch next.preload)
  return {next with links := (next.links ++ links).eraseDups, preload := []}

def needsPrune (w : Work) (s : Settings) :=
  s.pruneAll || (s.prune && s.loaded && (w.changed || s.suspect))

def initialFlags (w : Work) (s : Settings) : Option (Graph.Map Flags) :=
  if s.loaded && !w.changed then s.transplanted else none

/-- Only a provisional replacement and its unreachable dependencies
    need cleanup on a fresh install. An ordinary prune keeps its full scope. -/
def pruneCandidate (t : Tree) (all : Bool) (deferred : Locations) (n : Node) :=
  n.parent.isSome && (t.flagsAt n.location).extraneous && (all || deferred.contains n.location)

namespace Prune

/-- An absent optional peer is allowed. Only an incompatible provider newly
    exposed in the ancestor chain can make a removal unsafe. -/
def exposed (conflicts : List EdgeId) (e : Edge) : Bool :=
  e.kind == .peerOptional && e.dest.isSome && e.problem == some .invalid &&
    !conflicts.contains (idOf e)

def previous? (tree candidate : Tree) (conflicts : List EdgeId) (e : Edge) : Option String := do
  guard (exposed conflicts e)
  let old ← edge? tree e.src e.name
  guard (old.toDependency == e.toDependency && old.problem.isNone)
  let dest ← old.dest
  guard (!candidate.nodes.contains dest)
  let node ← tree.node? dest
  guard (node.error.isNone && satisfies tree node old)
  return dest

/-- Follow physical parents and the dependencies of a restored provider.
    Live nodes were already considered. An optional peer of a restored
    package must earn its own place on a later pass. -/
def support (tree candidate : Tree) (roots : List String) : Except Graph.Error Locations :=
  let next := fun loc =>
    match tree.node? loc with
    | none => []
    | some n =>
      let deps := (tree.edgesOut loc).filter fun e => e.kind != .peerOptional && e.problem.isNone
      (n.search.tail ++ n.link.toList ++ deps.filterMap (·.dest)).filter (!candidate.nodes.contains ·)
  Walk.reachableFrom next (roots.foldl Walk.Queue.push {}) tree.nodes.size

def remaining (restored : Locations) (unused : List String) :=
  unused.filter (!restored.contains ·)

/-- Reconnect before looking for fallbacks. Only affected trees make
    another pass, with strictly fewer locations left for deletion. -/
def apply (tree : Tree) (conflicts : List EdgeId) (kept : Locations) (unused : List String) :
    Except Graph.Error Tree := do
  if unused.isEmpty then return tree
  let candidate ← Mutation.remove tree (.ofList unused)
  let mut roots := []
  for loc in candidate.order do
    if (tree.flagsAt loc).extraneous && !kept.contains loc then continue
    for e in candidate.edgesOut loc do
      if let some dest := previous? tree candidate conflicts e then roots := dest :: roots
  if roots.isEmpty then
    -- Preserve the flags of the unpruned tree, as on a fresh install.
    return {candidate with flags := tree.flags.filter fun loc _ => candidate.nodes.contains loc}
  let restored ← support tree candidate roots
  let rest := remaining restored unused
  if _h : rest.length < unused.length then
    apply tree conflicts (kept ∪ restored) rest
  else throw ⟨"", "could not retain an optional peer provider during pruning"⟩
termination_by unused.length

end Prune

def finishTree (w : Work) (s : Settings) : Except Graph.Error Tree := do
  let tree ← match initialFlags w s with
    | some flags => Flags.fromStart w.tree flags
    | none => Flags.calculate w.tree
  let all := needsPrune w s
  if !all && (!s.prune || w.deferred.isEmpty) then return tree
  let stale := fun loc => tree.nodes.contains loc && (tree.flagsAt loc).extraneous
  let deferred ← if all then pure {} else
    dependencySet tree (w.deferred.toList.filter stale) (fun e => e.problem.isNone && e.dest.any stale)
  let unused := tree.all.filter (pruneCandidate tree all deferred)
  Prune.apply tree w.conflicts {} (unused.map (·.location))

def finish (w : Work) (s : Settings) : Except Error Result := do
  let tree ← (finishTree w s).mapError Error.graph
  let report ← (checkPackages tree s w.failures).mapError Error.package
  let verified ← (Verify.check ⟨tree, s, report.inert, w.conflicts⟩).mapError Error.invalid
  return ⟨verified, w.warnings, report.engineWarnings, w.changed⟩

structure Limits where
  steps : Nat := 100000
  peerDepth : Nat := 256

/-- All successful exits pass through finish, including already-solved
    lockfiles. Resource exhaustion is distinct from a peer conflict. -/
def run {m : Type → Type} [Monad m] (tree : Tree) (s : Settings) (fetch : Candidate.Fetch m)
    (limits : Limits := {}) (prefetch : List Candidate.Request → m Unit := fun _ => pure ())
    (transform : ModuleRules.Callback m := ModuleRules.skip) (notify : Progress.Observer m := Progress.ignore)
    (beforeEdit : Option Tree := none) : ExceptT Rejection m Result := do
  liftM (notify (.start .build))
  let reject := fun e => Rejection.mk (.graph e) []
  let t ← ExceptT.mk (pure ((Overrides.applyProject tree true).mapError reject))
  let env ← ExceptT.mk (pure ((Candidate.Environment.create t s).mapError reject))
  let mut work ← ExceptT.mk (pure ((initial t s (beforeEdit.getD t)).mapError reject))
  liftM (notify (.detail "idealTree buildDeps"))
  let next := fun (w : Work) => ExceptT.mk (m := m) (pure ((w.nextStep s).mapError (w.reject ∘ .graph)))
  let mut pending ← next work
  for _ in [:limits.steps] do
    let some (n, w) := pending | break
    liftM (notify (.start (.node n.location)))
    work ← step env ⟨fetch,transform⟩ w n limits.peerDepth prefetch notify
    liftM (notify (.stop (.node n.location)))
    pending ← next work
  if pending.isSome then
    throw (work.reject (.graph ⟨"ERESOLVELIMIT", "Resolution step limit exceeded"⟩))
  liftM (notify (.stop .build))
  liftM (notify (.start .flags))
  -- Includes final verification of the adjusted dependency flags and
  -- optional removals, including failures returned by checkPackages.
  let checked := (finish work s).mapError work.reject
  match checked with
  | .ok r =>
    liftM (notify (.stop .flags))
    return r
  | .error e =>
    liftM (notify (.stop .flags))
    throw e

end Vnpm.Resolver.Ideal
