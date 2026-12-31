import Vnpm.Resolver.Candidate
import Vnpm.Resolver.ModuleRules

namespace Vnpm.Resolver.Candidate

open Graph

structure Provider (m : Type → Type) where
  fetch : Fetch m
  transform : ModuleRules.Callback m

variable {m : Type → Type} [Monad m]

def checked {α : Type} (r : Except Graph.Error α) : ExceptT Error m α :=
  ExceptT.mk (pure (r.mapError Error.graph))

def need (opt : Option α) (message : String) : ExceptT Error m α :=
  match opt with
  | some value => pure value
  | none => throw (.graph ⟨"", message⟩)

def repair (env : Environment) (g : Group) (e : Edge) (q : Request) (doc : Json)
    (response : Except Graph.Error (Option Package.Extensions.Applied)) : Except Graph.Error Node := do
  let transformed ← response
  let pkg := (transformed.map (·.pkg)).getD doc
  let applied ← env.extensions.apply pkg
  return {fetched g e q (.ok applied.pkg) with
    extensionApplied := applied.provenance, moduleApplied := transformed.bind (·.provenance)}

def obtainNode (env : Environment) (provider : Provider m) (g : Group) (src : Node) (e : Edge) :
    ExceptT Error m Node := do
  let q ← checked (request env g src e)
  if !q.link then
    if let some member := workspace? env e then
      return Node.create g.source.realpath (Location.dependency "" e.name) member.pkg
        (some (Config.Path.relative g.source.realpath member.realpath))
  let answer ← provider.fetch q
  let .ok doc := answer | return fetched g e q answer
  if q.link || ((doc.text "version").isEmpty && q.spec.registry) then return fetched g e q answer
  -- Only a source failure can become an optional failure node. Invalid
  -- project extensions reject resolution even on optional candidates.
  checked (repair env g e q doc (← provider.transform doc))

structure Demand where
  src : Node
  edge : Edge
  required : Bool
  other : Option (Node × Edge) := none

def Group.atName (g : Group) (name : String) : ExceptT Error m Node :=
  need (child? g.tree "" name) ("lost virtual package " ++ name)

/-- Parent constraints take precedence. A second fetch can refine the
    peer's version only when it still satisfies the parent. -/
def choose (env : Environment) (provider : Provider m) (g : Group) (d : Demand) :
    ExceptT Error m Group := do
  let first ← obtainNode env provider g d.src d.edge
  let g' ← checked (g.insert env first d.required)
  let some (peerNode, peerEdge) := d.other | return g'
  let current ← need (edge? g'.tree peerNode.location peerEdge.name) "missing secondary peer request"
  if current.problem.isNone then return g'
  let second ← obtainNode env provider g' peerNode peerEdge
  if selectSecond g' d.edge second then return ← checked (g.insert env second d.required)
  return g'

def outstanding (g : Group) (node : Node) :=
  Collate.sortBy ((g.tree.edgesOut node.location).filter fun e =>
    e.kind.isPeer && (e.problem.isSome || e.dest.isNone)) (·.name)

def sameNode (g : Group) (n : Node) :=
  (g.tree.node? n.location).any (fun current => current.pkg == n.pkg && current.name == n.name)

/-- Only replacement trials carry parent virtual trees. Use the current
    project on rejection, without retaining old project trees in every group. -/
def sources (project : Tree) (source : Node) : PeerReport.Sources → PeerReport.Sources
  | [] => [(project, source)]
  | (outer, src) :: rest => (outer, source) :: sources project src rest

def explanation (g : Group) (e : Edge) (parent : Option Edge) (current : Node)
    (origins : PeerReport.Sources) (depth : Nat) : PeerReport.Report :=
  { owner := PeerReport.owner g.tree
    edge := PeerReport.edge g.tree e depth origins
    current := some (PeerReport.node g.tree current none {} depth origins)
    currentEdge := parent.map (fun edge => PeerReport.edge g.tree edge depth origins) }

def reject (project : Tree) (g : Group) (e : Edge) (parent : Option Edge) (current : Node) : Error :=
  let origins := sources project g.source g.parents
  .conflict ⟨e, parent, current, g.source,
    PeerReport.evidence (g.tree :: origins.map Prod.fst) (explanation g e parent current origins)⟩

/-- Build one virtual peer group. If a peer is already present and
    incompatible, try its own independent group before allowing a replacement.
    The depth limit is an explicit error, including in force mode. -/
def expand (env : Environment) (provider : Provider m) (group : Group) (d : Demand) :
    Nat → ExceptT Error m Group
  | 0 => throw (.graph ⟨"ERESOLVELIMIT", "Peer group exceeded the resolution depth limit"⟩)
  | fuel + 1 => do
    let mut g ← choose env provider group d
    if env.tree.opts.global && d.src.isRoot then return g
    let node ← g.atName d.edge.name
    for decl in outstanding g node do
      if !sameNode g node then break
      let e ← need (edge? g.tree node.location decl.name) "missing virtual peer"
      if e.problem.isNone && e.dest.isSome then continue
      let parent := edge? g.tree "" e.name
      let required := candidateRequired (g.required.contains node.location) e.kind
      let child : Demand := {src := node, edge := e, required}
      if e.dest.isNone then
        if let some owner := parent then
          let root ← need (g.tree.node? "") "missing virtual root"
          let both : Demand := {src := root, edge := owner, required, other := some (node, e)}
          g ← expand env provider g both fuel
          if !sameNode g node then break
          let updated ← need (edge? g.tree node.location e.name) "lost peer edge"
          if updated.problem.isNone then continue
          let dep ← g.atName e.name
          if tolerates env g || !g.required.contains dep.location || dep.error.isSome then
            g := {g with conflicts := idOf updated :: g.conflicts}
            continue
          throw (reject env.tree g updated parent dep)
        if optionalAbsent env g e then continue
        g ← expand env provider g child fuel
      else
        let current ← need (e.dest.bind g.tree.node?) "missing virtual destination"
        let base ← checked (start env node ((g.tree, g.source) :: g.parents))
        let trial ← expand env provider base child fuel
        let replacement ← trial.atName e.name
        if ← checked (canReplace g.tree current replacement) then
          g ← expand env provider g child fuel
          continue
        if tolerates env g || !g.required.contains node.location || current.error.isSome then continue
        throw (reject env.tree g e parent current)
    return g

def hoistable (t : Tree) (src : Node) (e : Edge) : Option Node := Id.run do
  let base := src.resolveParent.getD src.location
  let mut queue := t.all.filter (·.parent == some base)
  for _ in [:t.nodes.size] do
    let n :: rest := queue | return none
    if n.name == e.name && !(Bundle.bundler t n.location).any (!·.isEmpty) && satisfies t n e then
      return some n
    queue := rest ++ t.all.filter (·.parent == some n.location)
  return none

def shortcut (env : Environment) (src : Node) (e : Edge) : Option Node := do
  guard (e.kind == .peerOptional && !env.settings.requestedEdge e)
  guard (!env.settings.placement.updateNames.contains e.name)
  guard (!(e.dest.bind env.tree.node?).any env.settings.vulnerable)
  hoistable env.tree src e

def reusable (env : Environment) (g : Group) (e : Edge) : Option Node := do
  let virtualEdge ← edge? g.tree "" e.name
  guard virtualEdge.problem.isNone
  let n ← virtualEdge.dest.bind g.tree.node?
  guard (satisfies env.tree n e)
  return n

/-- All proposals for one source start from the same virtual root.
    Delay construction so a reusable package or optional peer shortcut
    still takes precedence, including when the root would fail to build. -/
structure Seed (env : Environment) (src : Node) where
  initial : Thunk (Except Graph.Error Group)
  correct : initial.get = start env src

def seed (env : Environment) (src : Node) : Seed env src :=
  ⟨Thunk.mk fun _ => start env src, rfl⟩

def Seed.select {env : Environment} {src : Node} (fresh : Seed env src)
    (kind : Kind) (reuse : Option Group) : Except Graph.Error Group :=
  match reuse with
  | some g => if kind.isPeer then .ok g else fresh.initial.get
  | none => fresh.initial.get

def propose (env : Environment) (provider : Provider m) (src : Node) (e : Edge)
    (reuse : Option Group) (limit : Nat) (fresh : Seed env src := seed env src) :
    ExceptT Error m Proposal := do
  if let some g := reuse then
    if let some dep := reusable env g e then return ⟨e, g, dep, .virtual⟩
  if let some dep := shortcut env src e then
    return ⟨e, {source := src, tree := env.tree}, dep, .project⟩
  let base ← checked (fresh.select e.kind reuse)
  let demand : Demand := {src, edge := e, required := e.kind != .peerOptional}
  let g ← expand env provider base demand limit
  return ⟨e, g, ← g.atName e.name, .virtual⟩

end Vnpm.Resolver.Candidate
