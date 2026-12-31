import Vnpm.Resolver.Mutation
import Vnpm.Graph.PeerReport

namespace Vnpm.Resolver.Place

open Graph

inductive Strategy where
  | hoisted | shallow | nested
  deriving Repr, BEq, DecidableEq

structure Options where
  strategy : Strategy := .hoisted
  force : Bool := false
  strict : Bool := false
  legacy : Bool := false
  updateNames : List String := []
  conflicts : List EdgeId := []
  /-- Only proposals from a virtual root have a sourceReference. -/
  origins : Option PeerReport.Sources := some []

structure Conflict where
  edge : Edge
  dep : Node
  mine : Bool
  force : Bool
  strict : Bool
  witness : Option Decision := none
  report : PeerReport.Report
  failure : Option PeerReport.Evidence := none
  deriving Repr

inductive Failure where
  | graph (error : Graph.Error)
  | peer (conflict : Conflict)
  deriving Repr

structure Placement where
  edge : Edge
  dep : Node
  parent : Option String
  depth : Nat
  checks : List Trial := []
  selected : Option Trial := none
  placed : Option Node := none
  detached : Bool := false
  detachedSource : Bool := false
  needEvaluation : List Node := []
  move : Option Mutation.Move := none
  deferred : Bool := false

def Placement.installed? (p : Placement) : Option Node :=
  if p.detached then none else p.placed

structure Result where
  tree : Tree
  conflicts : List EdgeId := []
  warnings : List Conflict := []
  placements : List Placement := []

def isMine (t : Tree) (edge : Edge) : Except Graph.Error Bool := do
  if Mutation.owned t edge.src then return true
  if !edge.kind.isPeer then return false
  let incoming := t.edgesIn edge.src
  if incoming.any (fun e => !e.kind.isPeer && Mutation.owned t e.src) then return true
  if !incoming.any (·.kind.isPeer) then return false
  return (← peerEntries t edge.src).any (fun entry => Mutation.owned t entry.edge.src)

def alreadyValid (ctx : Context) (opts : Options) (edge : Edge) : Bool :=
  edge.problem.isNone && !ctx.policy.explicitRequest && !opts.updateNames.contains edge.name &&
    (edge.dest.bind ctx.tree.node?).any (!ctx.policy.vulnerable ·)

def boundary (policy : Strategy) (target : Node) : Bool :=
  policy == .nested || (policy == .shallow && target.resolveParent == some "")

def search (ctx : Context) (strategy : Strategy) (edge : Edge) (dep : Node) (start : String) :
    Except Graph.Error (List Trial) := do
  let some initial := ctx.tree.node? start | throw ⟨"", "missing placement start"⟩
  let mut trials := []
  for loc in initial.search do
    let some n := ctx.tree.node? loc | throw ⟨"", "missing ancestor"⟩
    if !n.isTop && (edge? ctx.tree loc edge.name).any (·.kind.isPeer) then continue
    let trial ← ctx.attempt ⟨edge, dep, loc, start, []⟩ ctx.proposed.nodes.size
    trials := trial :: trials
    if trial.decision.result == .conflict || dep.error.isSome || boundary strategy n then break
  return trials.reverse

def best (trials : List Trial) : Option Trial :=
  trials.reverse.find? fun c => c.decision.result != .conflict

def bestSelf (trials : List Trial) : Option Trial :=
  trials.reverse.find? fun c => c.decision.self != .conflict

/-- Pick the highest successful placement. Only a permissive mode can
    fall back to the package alone or leave a peer unplaced. -/
def select (trials : List Trial) (opts : Options) (mine : Bool) : Except Unit (Option Trial) :=
  match best trials with
  | some c => .ok (some c)
  | none =>
    if !opts.force && (mine || opts.strict) then .error ()
    else .ok (bestSelf trials)

def effective (trial : Trial) :=
  if trial.decision.result == .conflict then trial.decision.self else trial.decision.result

def Placement.warning (p : Placement) (t proposed : Tree) (opts : Options) (mine : Bool)
    (e : Edge) (depth := 2) : Except Graph.Error Conflict := do
  let chosen := bestSelf p.checks
  let witness := chosen.bind fun trial => trial.conflicts.head?
  let current := resolve? t e.src e.name
  let via := if p.parent.isSome then some e else none
  let (request, initial) ← PeerReport.project t e current via
  let mut found := initial
  let mut peer := none
  let origins := opts.origins.getD []
  let nestedCurrent := p.parent.bind fun _ => do
    let old ← p.edge.dest.bind t.node?
    return PeerReport.node t old (some p.edge) {} depth
  if p.parent.isNone then
    if chosen.isNone then
      let candidate := (PeerReport.heading p.dep).set "dependents" (.arr [PeerReport.edge t p.edge depth])
      peer := some candidate
    else if let some trial := chosen then
      for item in trial.conflicts do
        let some old := child? t item.target item.dep.name | continue
        found := found <|> some (PeerReport.node t old none {} depth)
        peer := some (PeerReport.node proposed item.dep (some item.edge) {} depth origins)
        break
  let report : PeerReport.Report := {
    owner := if opts.origins.isSome then PeerReport.owner proposed else .null
    edge := request, current := found, peer, nestedCurrent}
  return ⟨e, p.dep, mine, opts.force, opts.strict, witness, report, none⟩

def Result.warn (r : Result) (c : Conflict) : Result :=
  { r with conflicts := idOf c.edge :: r.conflicts, warnings := r.warnings ++ [c] }

def Result.record (r : Result) (p : Placement) : Result :=
  { r with placements := r.placements ++ [p] }

def cycle? (ctx : Context) (target : String) (dep : Node) : Option Node := do
  let start ← ctx.tree.node? target
  start.search.findSome? fun loc =>
    (ctx.tree.node? loc).filter (fun p => !p.isTop && equivalent ctx.tree ctx.proposed p dep)

def placeOne (ctx : Context) (opts : Options) (mine : Bool) (r : Result) (p : Placement)
    (trial : Trial) : Except Graph.Error Result := do
  let edge := p.edge
  let dep := p.dep
  let target := trial.decision.target
  let p := {p with selected := some trial}
  let policy := ctx.policy
  if effective trial == .keep then
    let r ← if edge.kind.isPeer && edge.problem.isSome then
        r.warn <$> p.warning r.tree ctx.proposed opts mine edge
      else pure r
    let tree ← Mutation.deduplicate r.tree policy target true
    return {r.record p with tree}
  if let some ancestor := cycle? ctx target dep then
    let loop := Node.create r.tree.opts.root (Location.dependency target dep.name)
      ancestor.pkg (some ancestor.location)
    let tree ← Mutation.reconnect r.tree (r.tree.all ++ [loop]) [loop.location]
    return {r.record {p with placed := some loop} with tree}
  let changed ← Mutation.insert r.tree target dep opts.legacy r.conflicts
  let n := changed.installed
  let conflicts := match changed.move with
    | none => r.conflicts.filter (·.1 != n.location)
    | some m => (r.conflicts.filter (·.1 != m.before)).map (fun e => (m.location e.1, e.2))
  let mut r := {r with tree := changed.tree, conflicts}
  for e in changed.warn do r := r.warn (← p.warning ctx.tree ctx.proposed opts mine e)
  if edge.kind.isPeer && !satisfies r.tree n edge ctx.detached then r := r.warn (← p.warning r.tree ctx.proposed opts mine edge)
  if let some request := edge? r.tree edge.src edge.name then
    if request.problem.isNone then
      if let some loc := request.dest then
        if loc != n.location then
          r := {r with tree := ← Mutation.deduplicate r.tree policy loc}
  let tree ← Mutation.descendants r.tree policy target edge.name
  let detached := !tree.nodes.contains n.location
  return {r.record {p with placed := some n, detached, move := changed.move,
                            needEvaluation := changed.needEvaluation, deferred := changed.deferred} with tree}

def liftGraph {α : Type} (x : Except Graph.Error α) : Except Failure α :=
  x.mapError Failure.graph

/-- Only follow peers whose versions satisfy the real edge. The recursive
    depth is bounded by the candidate inventory. Any exhausted bound is
    reported and no partially rewritten tree is returned. -/
def placeGroup (ctx : Context) (opts : Options) (mine : Bool) (r : Result) (p : Placement)
    (fromLoc : String) : Nat → Except Failure Result
  | 0 => .error (.graph ⟨"", "placement exceeded the proposed peer inventory"⟩)
  | fuel + 1 => do
    let ctx := {ctx with tree := r.tree}
    if alreadyValid ctx opts p.edge then return r.record p
    let some start := deepest? r.tree fromLoc p.edge.name |
      throw (.graph ⟨"", "no nesting target for placement"⟩)
    let checks ← liftGraph (search ctx opts.strategy p.edge p.dep start)
    let p := {p with checks}
    let .ok choice := select checks opts mine | do
      let describe := fun depth => p.warning r.tree ctx.proposed opts mine ctx.entry depth
      let conflict ← liftGraph (describe 4)
      let depth := PeerReport.fullDepth (r.tree :: ctx.proposed :: (opts.origins.getD []).map Prod.fst)
      let full ← liftGraph (describe depth)
      let details : PeerReport.Evidence := ⟨conflict.report, full.report, depth⟩
      throw (.peer {conflict with failure := some details})
    let some trial := choice | do
      let conflict ← liftGraph (p.warning r.tree ctx.proposed opts mine p.edge)
      return (r.warn conflict).record p
    let step ← liftGraph (placeOne ctx opts mine r p trial)
    let some placement := step.placements.getLast? | throw (.graph ⟨"", "missing placement record"⟩)
    let some n := placement.placed | return step
    let some root := p.dep.parent | return step
    let mut current := step
    -- Dedupe may already have detached the just-placed node. Its peer
    -- declarations still participate, but no longer resolve in this tree.
    for decl in n.deps do
      let detachedSource := !current.tree.nodes.contains n.location
      let some e := if detachedSource then
          some {decl with src := n.location, dest := none, problem := decl.problem true false none : Edge}
        else edge? current.tree n.location decl.name | continue
      if !e.kind.isPeer || e.problem.isNone || current.conflicts.contains (idOf e) then continue
      let some peerDep := child? ctx.proposed root e.name | continue
      let detached := if detachedSource then some n else none
      if !satisfies current.tree peerDep e detached then continue
      let child : Placement := {edge := e, dep := peerDep, detachedSource,
                                parent := some p.edge.name, depth := p.depth + 1}
      current ← placeGroup {ctx with detached} opts mine current child start fuel
    return current

def run (ctx : Context) (dep : Node) (opts : Options := {}) : Except Failure Result := do
  let mine ← liftGraph (isMine ctx.tree ctx.entry)
  let p := {edge := ctx.entry, dep, parent := none, depth := 0 : Placement}
  let initial := {tree := ctx.tree, conflicts := opts.conflicts : Result}
  let r ← placeGroup ctx opts mine initial p ctx.entry.src ctx.proposed.nodes.size
  return {r with placements := r.placements.mergeSort (fun a b => a.depth ≤ b.depth)}

end Vnpm.Resolver.Place
