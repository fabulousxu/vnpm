import Vnpm.Resolver.Relations

namespace Vnpm.Resolver

open Graph

inductive Choice where
  | ok | keep | replace | conflict
  deriving Repr, BEq, DecidableEq, Inhabited, ReflBEq, LawfulBEq

def Choice.label : Choice → String
  | .ok => "OK"
  | .keep => "KEEP"
  | .replace => "REPLACE"
  | .conflict => "CONFLICT"

structure Policy where
  preferDedupe : Bool := false
  explicitRequest : Bool := false
  vulnerable : Node → Bool := fun _ => false
  sameRules : Node → Node → Bool := fun _ _ => true

structure Context where
  tree : Tree
  proposed : Tree
  entry : Edge
  policy : Policy := {}
  detached : Option Node := none

structure Attempt where
  edge : Edge
  dep : Node
  target : String
  deepest : String
  ancestors : List String := []

def Attempt.top (a : Attempt) := a.ancestors.isEmpty

def Attempt.source (a : Attempt) (ctx : Context) :=
  if a.top then ctx.tree else ctx.proposed

inductive Step where
  | done (result : Choice)
  | peers (result : Choice) (onConflict : Choice := .conflict)
  deriving Repr, BEq

def Step.finish : Step → Bool → Choice
  | .done state, _ => state
  | .peers state onConflict, bad => if bad then onConflict else state

def Step.self : Step → Choice
  | .done state | .peers state _ => state

def Step.checkPeers : Step → Bool
  | .peers .. => true
  | _ => false

structure Decision where
  dep : Node
  edge : Edge
  target : String
  level : Nat
  result : Choice
  self : Choice
  deriving Repr

structure Trial where
  decision : Decision
  children : List Decision := []
  deriving Repr

def Trial.conflicts (r : Trial) : List Decision :=
  (r.children.filter (·.result == .conflict)).mergeSort (fun a b => a.level ≤ b.level)

def Context.sibling? (ctx : Context) (a : Attempt) (name : String) : Option Node :=
  a.dep.parent.bind (fun parent => child? ctx.proposed parent name)

def Context.replacementPeers (ctx : Context) (a : Attempt) (entry : Node) :
    Except Graph.Error Bool := do
  let next := fun loc => (((ctx.tree.edgesOut loc).filter peer).filter
    (fun e => (ctx.sibling? a e.name).isNone)).filterMap (·.dest)
  let group ← Walk.reachableFrom next (Walk.Queue.push {} entry.location) ctx.tree.nodes.size
  for loc in group do
    for e in (ctx.tree.edgesOut loc).filter peer do
      let some candidate := ctx.sibling? a e.name | continue
      if !satisfies ctx.tree candidate e then return false
  return true

/-- An overlapping entry set must be replaceable as a whole or have
    space to nest more deeply. This handles peer cycles without mutation. -/
def Context.canMove (ctx : Context) (a : Attempt) (cur : Node) : Except Graph.Error Bool := do
  let t := ctx.tree
  let ignored := ((ctx.proposed.all.filter (·.parent == a.dep.parent)).map (·.name))
  for entry in ← peerEntries t cur.location do
    let e := entry.edge
    if e.src == ctx.entry.src && e.indexKey == ctx.entry.indexKey then continue
    let some node := e.dest.bind t.node? | throw ⟨"", "peer entry target missing"⟩
    if let some rep := ctx.sibling? a node.name then
      if ← canReplace t node rep ignored (ctx.policy.sameRules node rep) then continue
    else if ← ctx.replacementPeers a node then continue
    for loc in entry.members do
      let some member := t.node? loc | throw ⟨"", "missing peer"⟩
      let some deep := deepest? t e.src member.name | throw ⟨"", "no nesting target for peer"⟩
      if descendant t a.target deep then return false
  return true

def Context.shadowed (ctx : Context) (a : Attempt) : Bool := Id.run do
  if a.target == ctx.entry.src then return false
  let some prev := resolve? ctx.tree a.target a.edge.name | return false
  return (ctx.tree.edgesIn prev.location).any fun e =>
    e.problem.isNone && descendant ctx.tree e.src a.target && !satisfies ctx.tree a.dep e

def Context.current (ctx : Context) (a : Attempt) (cur : Node) : Except Graph.Error Step := do
  let t := ctx.tree
  let dep := a.dep
  let policy := ctx.policy
  let explicitRequest := a.top && policy.explicitRequest
  let prefer := policy.preferDedupe || a.edge.kind.isPeer
  let accepted := satisfies (a.source ctx) cur a.edge ctx.detached
  let overrideEdge := !satisfies (a.source ctx) dep a.edge ctx.detached
  if equivalent ctx.proposed t dep cur && (accepted || overrideEdge) then
    return .done (if explicitRequest then .replace else .keep)
  let order := compareVersions dep cur
  let upgrade := order == some .gt || order == some .eq ||
    (order == some .lt && policy.vulnerable cur && !policy.vulnerable dep)
  let keep := accepted && (!explicitRequest || prefer)
  if upgrade || (prefer && !keep) then
    if ← canReplace t cur dep [] (policy.sameRules cur dep) then
      return .peers .replace (if keep then .keep else .conflict)
  if keep then return .done .keep
  if a.target != a.deepest then return .done .conflict
  if !a.edge.kind.isPeer then
    if a.top && a.target == a.edge.src then return .peers .replace
    if a.top then return .done .conflict
  if ← ctx.canMove a cur then return .peers .replace
  return .done .conflict

def Context.step (ctx : Context) (a : Attempt) : Except Graph.Error Step := do
  let t := ctx.tree
  let some parent := t.node? a.target | throw ⟨"", "missing placement target"⟩
  let cur := child? t a.target a.edge.name
  if a.dep.error.isSome then return .done (if cur.isSome then .replace else .ok)
  if let some e := edge? t a.target a.edge.name then
    if e.kind.isPeer && !parent.isTop then return .done .conflict
    if cur.isNone && !(a.top && a.edge.src == e.src) && !satisfies t a.dep e then
      return .done .conflict
  if let some cur := cur then return ← ctx.current a cur
  if ctx.shadowed a then return .done .conflict
  return .peers .ok

/-- A peer path cannot revisit a package. Its length is bounded by the
    virtual inventory size. Malformed inventories report an error. -/
def Context.attempt (ctx : Context) (a : Attempt) : Nat → Except Graph.Error Trial
  | 0 => .error ⟨"", "peer traversal exhausted the proposed inventory"⟩
  | depth + 1 => do
    let action ← ctx.step a
    let mut children := #[]
    let mut failed := false
    if action.checkPeers then
      let path := a.dep.location :: a.ancestors
      for e in ctx.proposed.edgesOut a.dep.location do
        if !e.kind.isPeer then continue
        let some loc := e.dest | continue
        if path.contains loc then continue
        let some dep := ctx.proposed.node? loc | throw ⟨"", "missing proposed peer"⟩
        let some target := deepest? ctx.tree a.target dep.name | throw ⟨"", "missing peer target"⟩
        let some deep := deepest? ctx.tree a.deepest dep.name | throw ⟨"", "missing peer boundary"⟩
        let result ← ctx.attempt ⟨e, dep, target, deep, path⟩ depth
        if result.decision.result == .conflict then failed := true
        children := (children.push result.decision) ++ result.children.toArray
    let d := {dep := a.dep, edge := a.edge, target := a.target, level := a.ancestors.length,
              result := action.finish failed, self := action.self}
    return ⟨d, children.toList⟩

def Context.check (ctx : Context) (target : String) (dep : Node) : Except Graph.Error Trial := do
  let some deep := deepest? ctx.tree ctx.entry.src ctx.entry.name | throw ⟨"", "no nesting target"⟩
  ctx.attempt ⟨ctx.entry, dep, target, deep, []⟩ ctx.proposed.nodes.size

end Vnpm.Resolver
